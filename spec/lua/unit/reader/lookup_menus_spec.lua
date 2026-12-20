-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("reader lookup menus", function()
    local shown

    local function logger_stub()
        return { dbg = function() end, warn = function() end, err = function() end }
    end

    before_each(function()
        ZenSpec.stub(_G, { G_reader_settings = ZenSpec.memorySettings() }) -- writes stay in this test
        shown = nil
        _G.ZEN_SPEC_PLUGIN = nil
        ZenSpec.replace("apps/reader/readerui", { handleEvent = function() return "reader" end })
        ZenSpec.replace("apps/reader/modules/readerview", { paintTo = function() end })
        ZenSpec.replace("apps/reader/modules/readerbookmark", {})
        ZenSpec.replace("modules/reader/highlights/menu/handles", {
            attach = function() end,
            suppressReaderTaps = function(highlight) highlight.suppressed = (highlight.suppressed or 0) + 1 end,
        })
        ZenSpec.replace("common/core/zen_logger", { new = logger_stub })
        ZenSpec.fake("gettext")
        ZenSpec.fake("device")
        ZenSpec.replace("ui/widget/iconwidget", {
            init = function(self) self.file = self.file or "resources/icons/icon-not-found.svg" end,
        })
        require("common/ui/icons/icon_packs").initialize({ features = {}, custom_icons = {} })
        ZenSpec.replace("ui/event", {
            new = function(_, name, ...)
                return { handler = "on" .. name, args = { ... }, name = name }
            end,
        })
        ZenSpec.fake("ui/uimanager", {
            show = function(_, widget) shown = widget end,
            scheduleIn = function(_, _, callback) callback() end,
            nextTick = function(_, callback) callback() end,
        })
        ZenSpec.replace("ui/widget/infomessage", {
            new = function(_, spec) return spec end,
        })
    end)

    after_each(function()
        _G.ZEN_SPEC_PLUGIN = nil
        ZenSpec.unload("modules/reader/highlights/menu")
        ZenSpec.unload("modules/reader/dict_quick_lookup")
    end)

    describe("highlight tap grace period", function()
        local ReaderUI, ReaderHighlight, highlight

        before_each(function()
            ReaderUI = require("apps/reader/readerui")
            ZenSpec.replace("ui/widget/buttondialog", {})
            ReaderHighlight = {
                onHoldRelease = function() return "released" end,
                clear = function(self) self.hold_pos, self.selected_text = nil, nil; return "cleared" end,
            }
            ZenSpec.replace("apps/reader/modules/readerhighlight", ReaderHighlight)
            _G.ZEN_SPEC_PLUGIN = { config = { features = { highlight_lookup = true } } }
            ZenSpec.applyFeature("modules/reader/highlights/menu")
            highlight = setmetatable({}, { __index = ReaderHighlight })
        end)

        it("consumes reader taps and double taps until the deadline, then resumes", function()
            local time = require("ui/time")
            highlight._zen_highlight_tap_until = time.now() + time.ms(600)
            local ui = { highlight = highlight }
            local Event = require("ui/event")
            for _i, kind in ipairs({ "tap", "double_tap" }) do
                assert.is_true(ReaderUI.handleEvent(ui, Event:new("Gesture", { ges = kind })))
            end
            assert.are.equal("reader", ReaderUI.handleEvent(ui, Event:new("Gesture", { ges = "swipe" })))
            assert.are.equal("reader", ReaderUI.handleEvent(ui, Event:new("GotoPage", 2)))
            assert.are.equal("reader", ReaderUI.handleEvent({}, Event:new("Gesture", { ges = "tap" })))
            highlight._zen_highlight_tap_until = time.now() - time.ms(1)
            assert.are.equal("reader", ReaderUI.handleEvent(ui, Event:new("Gesture", { ges = "tap" })))
            assert.is_nil(highlight._zen_highlight_tap_until)
        end)

        it("arms the guard on selection release and when clearing an active selection", function()
            assert.are.equal("released", highlight:onHoldRelease())
            assert.is_nil(highlight.suppressed)
            highlight.selected_text, highlight.hold_pos = {}, {}
            assert.are.equal("released", highlight:onHoldRelease())
            assert.are.equal(1, highlight.suppressed)
            assert.are.equal("cleared", highlight:clear())
            assert.are.equal(2, highlight.suppressed)
            highlight:clear()
            assert.are.equal(2, highlight.suppressed)
        end)

        it("keeps stock input when highlight customization is disabled", function()
            _G.ZEN_SPEC_PLUGIN.config.features.highlight_lookup = false
            highlight.selected_text, highlight.hold_pos = {}, {}
            highlight:onHoldRelease()
            highlight:clear()
            assert.is_nil(highlight.suppressed)
            highlight._zen_highlight_tap_until = require("ui/time").now() + require("ui/time").ms(600)
            assert.are.equal("reader", ReaderUI.handleEvent({ highlight = highlight },
                require("ui/event"):new("Gesture", { ges = "tap" })))
        end)
    end)

    for _i, api in ipairs({ "new", "legacy" }) do
        describe(api .. " dictionary action safety", function()
            local online, deferred, errors

            local function layout(assistant, original)
                local ReaderHighlight = {}
                local DictQuickLookup = {}
                if api == "new" then
                    DictQuickLookup.buildButtonLayout = function() return original or {} end
                else
                    DictQuickLookup.init = function(self)
                        self.buttons = original or {}
                        self.ui:handleEvent({
                            handler = "onDictButtonsReady", args = { self, self.buttons },
                        })
                    end
                end
                ZenSpec.replace("apps/reader/modules/readerhighlight", ReaderHighlight)
                ZenSpec.replace("ui/widget/dictquicklookup", DictQuickLookup)
                ZenSpec.replace("ui/translator", {})
                _G.ZEN_SPEC_PLUGIN = {
                    config = {
                        features = { dict_quick_lookup = true },
                        highlight_lookup = {},
                        dict_quick_lookup = { allow_unknown_items = true, bottom_sheet = false },
                    },
                }
                ZenSpec.applyFeature("modules/reader/dict_quick_lookup")
                local widget = {
                    word = "original", lookupword = "lookup",
                    ui = {
                        assistant = assistant,
                        handleEvent = function(_, event)
                            ReaderHighlight.onDictButtonsReady({}, event.args[1], event.args[2])
                        end,
                    },
                }
                if api == "new" then return DictQuickLookup.buildButtonLayout(widget) end
                DictQuickLookup.init(widget)
                return widget.buttons
            end

            local function ai_button(buttons)
                for _j, row in ipairs(buttons) do
                    for _k, button in ipairs(row) do
                        if button.id == "zen_ai_assistant" then return button end
                    end
                end
            end

            before_each(function()
                online, deferred, errors = {}, {}, {}
                ZenSpec.replace("ui/network/manager", {
                    runWhenOnline = function(_, callback) online[#online + 1] = callback end,
                })
                package.loaded["ui/uimanager"].nextTick = function(_, callback)
                    deferred[#deferred + 1] = callback
                end
                ZenSpec.replace("common/core/zen_logger", { new = function()
                    local logger = logger_stub()
                    logger.err = function(...) errors[#errors + 1] = { ... } end
                    return logger
                end })
            end)

            for _j, method in ipairs({ "showAskDialog", "show" }) do
                it("opens the AI dialog using " .. method .. " after going online", function()
                    local called
                    local dialog = { [method] = function(self, word) called = { self, word } end }
                    local button = ai_button(layout({
                        isConfigured = function() return true end, assistant_dialog = dialog,
                    }))
                    assert.is_not_nil(button)
                    assert.are.equal(ZenSpec.root .. "/icons/lookup_ai.svg", button.icon)
                    local icon_widget = { icon = button.icon }
                    require("ui/widget/iconwidget").init(icon_widget)
                    assert.are.equal(button.icon, icon_widget.file)
                    button.callback()
                    assert.is_nil(called)
                    online[1]()
                    assert.is_nil(called)
                    deferred[1]()
                    assert.same({ dialog, "lookup" }, called)
                    assert.are.equal(0, #errors)
                end)
            end

            it("translates the queried word instead of the matched headword", function()
                local buttons = layout(nil, {
                    { { id = "translate", callback = function() error("stock translate must not run") end } },
                })
                local translated
                require("ui/translator").showTranslation = function(_, word, is_quick_lookup)
                    translated = { word, is_quick_lookup }
                end
                local translate
                for _j, row in ipairs(buttons) do
                    for _k, button in ipairs(row) do
                        if button.id == "translate" then translate = button end
                    end
                end
                assert.is_not_nil(translate)
                translate.callback()
                assert.same({ "original", true }, translated)
            end)

            it("omits the AI button when the plugin API is unavailable", function()
                assert.is_nil(ai_button(layout(nil)))
                assert.is_nil(ai_button(layout({ assistant_dialog = { show = function() end } })))
                assert.is_nil(ai_button(layout({
                    isConfigured = function() return true end, assistant_dialog = {},
                })))
            end)

            it("does not launch an unconfigured assistant", function()
                ai_button(layout({
                    isConfigured = function() return false end,
                    assistant_dialog = { showAskDialog = function() error("must not open") end },
                })).callback()
                assert.are.equal(0, #online)
                assert.are.equal(0, #errors)
                assert.is_nil(shown)
            end)

            it("contains AI failures after the button callback has returned", function()
                local assistant = {
                    isConfigured = function() return true end,
                    assistant_dialog = { showAskDialog = function() error("dialog failed") end },
                }
                ai_button(layout(assistant)).callback()
                online[1]()
                assert.has_no.errors(deferred[1])
                assert.are.equal(1, #errors)
                assert.is_not_nil(shown.text)

                shown = nil
                ai_button(layout(assistant)).callback()
                assistant.assistant_dialog = nil
                online[2]()
                assert.has_no.errors(deferred[2])
                assert.are.equal(2, #errors)
                assert.is_not_nil(shown.text)
            end)

            it("contains configuration and network scheduling failures", function()
                ai_button(layout({
                    isConfigured = function() error("configuration failed") end,
                    assistant_dialog = { showAskDialog = function() end },
                })).callback()
                assert.are.equal(1, #errors)
                assert.are.equal(0, #online)

                ai_button(layout({
                    isConfigured = function() return true end,
                    assistant_dialog = { showAskDialog = function() end },
                })).callback()
                package.loaded["ui/uimanager"].nextTick = function() error("scheduling failed") end
                assert.has_no.errors(online[1])
                assert.are.equal(2, #errors)

                package.loaded["ui/network/manager"].runWhenOnline = function()
                    error("network failed")
                end
                assert.has_no.errors(ai_button(layout({
                    isConfigured = function() return true end,
                    assistant_dialog = { showAskDialog = function() end },
                })).callback)
                assert.are.equal(3, #errors)
            end)

            it("contains failed dictionary tap and hold actions", function()
                local buttons = layout(nil, {{
                    { id = "search", callback = function() error("search failed") end },
                    { id = "third_party", hold_callback = function() error("hold failed") end },
                }})
                local failures = 0
                for _j, row in ipairs(buttons) do
                    for _k, button in ipairs(row) do
                        if button.callback then
                            assert.has_no.errors(button.callback)
                            failures = failures + 1
                        end
                        if button.hold_callback then
                            assert.has_no.errors(button.hold_callback)
                            failures = failures + 1
                        end
                    end
                end
                assert.are.equal(3, failures) -- translation, search, third-party hold
                assert.are.equal(3, #errors)
                assert.is_not_nil(shown.text)
            end)
        end)
    end

    it("preserves lookup callback arguments and return values", function()
        local callback = require("modules/reader/selection/lookup_plugin_items").safeCallback(function(a, b)
            assert.are.equal("word", a)
            assert.is_nil(b)
            return true, nil, "handled"
        end)
        local handled, empty, result = callback("word", nil)
        assert.is_true(handled)
        assert.is_nil(empty)
        assert.are.equal("handled", result)
        assert.is_nil(shown)
    end)

    it("contains failed highlight tap, hold, and deferred Wikipedia actions", function()
        local dialog_spec, deferred, errors = nil, nil, {}
        ZenSpec.replace("ui/widget/buttondialog", {
            new = function(_, spec) dialog_spec = spec; return spec end,
        })
        ZenSpec.replace("common/core/zen_logger", { new = function()
            local logger = logger_stub()
            logger.err = function(...) errors[#errors + 1] = { ... } end
            return logger
        end })
        package.loaded["ui/uimanager"].scheduleIn = function(_, _, callback) deferred = callback end
        local ReaderHighlight = { onShowHighlightMenu = function() end }
        ZenSpec.replace("apps/reader/modules/readerhighlight", ReaderHighlight)
        _G.ZEN_SPEC_PLUGIN = {
            config = {
                features = { highlight_lookup = true },
                highlight_lookup = { show_wikipedia = true },
            },
        }
        ZenSpec.applyFeature("modules/reader/highlights/menu")
        ReaderHighlight.onShowHighlightMenu({
            selected_text = { text = "word" }, hold_pos = {}, ui = {},
            lookupWikipedia = function() error("Wikipedia failed") end,
            _highlight_buttons = {
                ai_assistant = function() return {
                    callback = function() error("AI failed") end,
                } end,
                xray_lookup = function() return {
                    text = "X-Ray", hold_callback = function() error("X-Ray failed") end,
                } end,
            },
        })
        local icon_widget = { icon = dialog_spec.buttons[1][5].icon }
        require("ui/widget/iconwidget").init(icon_widget)
        assert.are.equal(ZenSpec.root .. "/icons/lookup_ai.svg", icon_widget.file)
        local failures = 0
        for _i, row in ipairs(dialog_spec.buttons) do
            for _j, button in ipairs(row) do
                if button.callback then
                    assert.has_no.errors(button.callback)
                    failures = failures + 1
                end
                if button.hold_callback then
                    assert.has_no.errors(button.hold_callback)
                    failures = failures + 1
                end
            end
        end
        assert.has_no.errors(deferred)
        assert.are.equal(7, failures)
        assert.are.equal(7, #errors)
        assert.is_not_nil(shown.text)
    end)

    describe("highlight note editor", function()
        local bookmark, InputDialog, native_spec, saved, cancelled, original_new
        local screen_height, keyboard_height

        before_each(function()
            saved, cancelled = false, false
            screen_height, keyboard_height = 800, 300
            ZenSpec.replace("apps/reader/modules/readerhighlight", {})
            ZenSpec.replace("ui/widget/buttondialog", {})
            ZenSpec.fake("device", { screen = {
                getHeight = function() return screen_height end,
            } })
            ZenSpec.replace("common/core/date_format", { formatISODate = function(value)
                assert.are.equal("2026-10-18 12:01:00", value)
                return "October 18 2026"
            end })
            ZenSpec.replace("common/ui/zen_modal_close", { installDialog = function(dialog, callback)
                dialog.close_callback = callback
            end })
            InputDialog = { new = function(_class, spec)
                spec.dialog_frame = { getSize = function() return { h = spec.text_height + 100 } end }
                spec._input_widget = {
                    getKeyboardDimen = function() return { h = keyboard_height } end,
                    getLineHeight = function() return 20 end,
                }
                spec.reinit = function(self)
                    self.text_height = self.orig_text_height
                    self.reinitialized = true
                end
                return spec
            end }
            original_new = InputDialog.new
            ZenSpec.replace("ui/widget/inputdialog", InputDialog)
            native_spec = {
                input = "Existing note", allow_newline = true,
                add_scroll_buttons = true, use_available_height = true,
                buttons = {{
                    { text = "Cancel", id = "close", callback = function() cancelled = true end },
                    { text = "Paste", callback = function() end },
                    { text = "Save", is_enter_default = true, callback = function() saved = true end },
                }},
            }
            local ReaderBookmark = { setBookmarkNote = function(self)
                self.editor = InputDialog:new(native_spec)
                return "native"
            end }
            ZenSpec.replace("apps/reader/modules/readerbookmark", ReaderBookmark)
            bookmark = setmetatable({ ui = { annotation = { annotations = {{
                datetime = "2026-10-18 12:01:00", page = 7,
            }} } }, getBookmarkPageString = function(_self, page) return tostring(page) end },
                { __index = ReaderBookmark })
            _G.ZEN_SPEC_PLUGIN = { config = { features = { highlight_lookup = true } } }
            ZenSpec.applyFeature("modules/reader/highlights/menu")
        end)

        it("keeps Save and moves cancellation to the X and standard dismissal", function()
            local save_button = native_spec.buttons[1][3]
            assert.are.equal("native", bookmark:setBookmarkNote(1))
            local editor = bookmark.editor
            assert.same({{ save_button }}, editor.buttons)
            assert.are.equal("Existing note", editor.input)
            assert.is_false(editor.add_scroll_buttons)
            assert.is_false(editor.use_available_height)
            assert.are.equal(150, editor.text_height)
            assert.is_nil(editor.reinitialized)
            assert.are.equal("   October 18 2026 · Page 7", editor.description)
            assert.are.equal("2026-10-18 12:01:00", bookmark.ui.annotation.annotations[1].datetime)
            assert.are.equal(original_new, InputDialog.new)
            editor.buttons[1][1].callback()
            assert.is_true(saved)
            editor.close_callback()
            assert.is_true(cancelled)
            cancelled = false
            assert.is_true(editor:onCloseDialog())
            assert.is_true(cancelled)
        end)

        it("leaves space around the editor when the keyboard opens on a short screen", function()
            screen_height, keyboard_height = 320, 150
            bookmark:setBookmarkNote(1)
            assert.are.equal(30, bookmark.editor.text_height)
            assert.is_true(bookmark.editor.reinitialized)
        end)

        it("keeps the stock editor when highlight customization is disabled", function()
            _G.ZEN_SPEC_PLUGIN.config.features.highlight_lookup = false
            bookmark:setBookmarkNote(1)
            assert.are.equal(3, #bookmark.editor.buttons[1])
            assert.is_true(bookmark.editor.add_scroll_buttons)
            assert.is_nil(bookmark.editor.close_callback)
        end)

        it("restores the input dialog factory after a constructor error", function()
            local failing_new = function() error("constructor failed") end
            InputDialog.new = failing_new
            assert.has_error(function() bookmark:setBookmarkNote(1) end)
            assert.are.equal(failing_new, InputDialog.new)
        end)
    end)

    it("renders the enabled highlight actions and dispatches their callbacks", function()
        local dialog_spec
        ZenSpec.replace("ui/widget/buttondialog", {
            new = function(_, spec)
                dialog_spec = spec
                return spec
            end,
        })
        local ReaderHighlight = { onShowHighlightMenu = function() return "stock" end }
        ZenSpec.replace("apps/reader/modules/readerhighlight", ReaderHighlight)
        _G.ZEN_SPEC_PLUGIN = {
            config = {
                features = { highlight_lookup = true },
                highlight_lookup = { show_wikipedia = true },
            },
        }
        ZenSpec.applyFeature("modules/reader/highlights/menu")

        local calls, events = {}, {}
        local highlight = {
            selected_text = { text = "deterministic" },
            hold_pos = { x = 10, y = 20 },
            ui = { handleEvent = function(_, event) events[#events + 1] = event end },
            saveHighlight = function(_, close) calls.saved = close end,
            onClose = function() calls.closed = (calls.closed or 0) + 1 end,
            lookupWikipedia = function() calls.wikipedia = true end,
            translate = function(_, index) calls.translated = index end,
            onHighlightSearch = function() calls.searched = true end,
            _getDialogAnchor = function() return { x = 1, y = 2 } end,
        }
        ReaderHighlight.onShowHighlightMenu(highlight, 7)

        assert.are.equal(dialog_spec, shown)
        assert.same({
            "lookup.wikipedia", "lookup.dictionary",
            "lookup.translate", "lookup.search",
            require("libs/libkoreader-lfs").currentdir() .. "/resources/icons/mdlight/appbar.settings.svg",
        }, (function()
            local icons = {}
            for _i, button in ipairs(dialog_spec.buttons[1]) do
                icons[#icons + 1] = button.icon
            end
            return icons
        end)())
        dialog_spec.buttons[1][1].callback()
        dialog_spec.buttons[1][2].callback()
        dialog_spec.buttons[1][3].callback()
        dialog_spec.buttons[1][4].callback()
        assert.is_nil(calls.saved)
        assert.is_true(calls.wikipedia)
        assert.are.equal(7, calls.translated)
        assert.is_true(calls.searched)
        assert.are.equal(1, calls.closed)
        assert.are.equal("LookupWord", events[1].name)
        assert.same({ "deterministic", true }, events[1].args)
        local opened
        ZenSpec.replace("modules/settings/page", { show = function(plugin, options)
            opened = { plugin = plugin, path = options.path }
        end })
        dialog_spec.buttons[1][5].callback()
        assert.are.equal(_G.ZEN_SPEC_PLUGIN, opened.plugin)
        assert.same({ { key = "text", value = "Reader" }, { key = "text", value = "Highlight" } }, opened.path)
        assert.are.equal(2, calls.closed)
    end)

    it("delegates the highlight menu when disabled and ignores empty selections", function()
        local stock_calls = 0
        local ReaderHighlight = {
            onShowHighlightMenu = function()
                stock_calls = stock_calls + 1
                return "stock"
            end,
        }
        ZenSpec.replace("apps/reader/modules/readerhighlight", ReaderHighlight)
        ZenSpec.replace("ui/widget/buttondialog", { new = function(_, spec) return spec end })
        _G.ZEN_SPEC_PLUGIN = { config = { features = { highlight_lookup = false } } }
        ZenSpec.applyFeature("modules/reader/highlights/menu")
        assert.are.equal("stock", ReaderHighlight.onShowHighlightMenu({}))
        assert.are.equal(1, stock_calls)

        _G.ZEN_SPEC_PLUGIN.config.features.highlight_lookup = true
        assert.is_nil(ReaderHighlight.onShowHighlightMenu({}))
        assert.is_nil(shown)
    end)

    it("saves a new highlight without offering Extend", function()
        local saved_settings = G_reader_settings
        finally(function() _G.G_reader_settings = saved_settings end)
        _G.G_reader_settings = ZenSpec.memorySettings({ highlight_color = "blue" })
        ZenSpec.replace("ui/widget/buttondialog", { new = function(_, spec) return spec end })
        local ReaderHighlight = { onShowHighlightMenu = function() return "stock" end }
        ZenSpec.replace("apps/reader/modules/readerhighlight", ReaderHighlight)
        _G.ZEN_SPEC_PLUGIN = {
            config = { features = { highlight_lookup = true }, highlight_lookup = {} },
        }
        ZenSpec.applyFeature("modules/reader/highlights/menu")

        local saved, selected = false, false
        local select_callback = function() selected = true end
        local noted
        local highlight
        highlight = {
            selected_text = { text = "start of a multipage highlight" },
            hold_pos = { x = 10, y = 20 },
            view = { highlight = { saved_color = "red" } },
            _fallback_color = "gray",
            setSelectionColor = function(self) self.selection_color = self.view.highlight.saved_color end,
            saveHighlight = function(self, extend)
                saved = { color = self.view.highlight.saved_color, extend = extend }
            end,
            onClose = function() end,
            _highlight_buttons = {
                ["01_select"] = function(this, index)
                    assert.are.equal("start of a multipage highlight", this.selected_text.text)
                    assert.is_nil(index)
                    return { enabled = true, callback = select_callback }
                end,
                ["04_add_note"] = function()
                    return { text = "Add note", callback = function() noted = highlight.view.highlight.saved_color end }
                end,
            },
        }
        ReaderHighlight.onShowHighlightMenu(highlight)

        assert.same({ "lookup.highlight", "lookup.dictionary", "lookup.translate", "lookup.search" }, {
            shown.buttons[1][1].icon, shown.buttons[1][3].icon,
            shown.buttons[1][4].icon, shown.buttons[1][5].icon,
        })
        assert.are.equal(5, #shown.buttons[1])
        assert.are.equal(1, #shown.buttons)
        assert.is_nil(shown.buttons[1][2].text)
        shown.buttons[1][2].callback()
        assert.are.equal("blue", noted)
        shown.buttons[1][1].callback()
        assert.same({ color = "blue", extend = true }, saved)
        assert.are.equal("blue", highlight.selection_color)
        assert.is_false(selected)

        G_reader_settings:delSetting("highlight_color")
        highlight.view.highlight.saved_color = "red"
        highlight.selected_text._zen_resized = true
        shown.buttons[1][1].callback()
        assert.same({ color = "gray", extend = false }, saved)
        assert.are.equal("gray", highlight.selection_color)
    end)

    it("asks for a color before saving when Choose color is on", function()
        local saved_settings = G_reader_settings
        finally(function() _G.G_reader_settings = saved_settings end)
        _G.G_reader_settings = ZenSpec.memorySettings({ highlight_color = "blue" })
        ZenSpec.replace("ui/widget/buttondialog", { new = function(_, spec) return spec end })
        ZenSpec.replace("ui/widget/buttonselector", { new = function(_, spec) return spec end })
        local ReaderHighlight = { onShowHighlightMenu = function() return "stock" end }
        ZenSpec.replace("apps/reader/modules/readerhighlight", ReaderHighlight)
        _G.ZEN_SPEC_PLUGIN = {
            config = { features = { highlight_lookup = true }, highlight_lookup = { choose_color = true } },
        }
        ZenSpec.applyFeature("modules/reader/highlights/menu")

        local saved, closed = nil, false
        local highlight = {
            selected_text = { text = "words" },
            hold_pos = { x = 10, y = 20 },
            view = { highlight = { saved_color = "red" } },
            setSelectionColor = function() end,
            getHighlightColorList = function() return { { "Red", "red" }, { "Custom 1", "custom1" } } end,
            -- Stable KOReader swaps selected_text for the sentence-extended copy
            saveHighlight = function(self, extend)
                if extend then self.selected_text = { text = self.selected_text.text } end
                saved = { color = self.selected_text.color or self.view.highlight.saved_color, extend = extend }
            end,
            onClose = function() closed = true end,
        }
        ReaderHighlight.onShowHighlightMenu(highlight)
        local menu = shown
        menu.buttons[1][1].callback()

        assert.is_nil(saved)
        assert.are.equal("blue", shown.current_value)
        assert.is_true(shown.apply_current_value)
        assert.are.equal("custom1", shown.values[2][2])
        shown.callback("custom1")
        assert.same({ color = "custom1", extend = true }, saved)
        assert.is_true(closed)

        -- v2026.07: names come from highlight_colors, swatches go to bg_colors
        highlight.highlight_colors = { { "Red", "red" }, { "Custom 1", "custom1" } }
        highlight.getHighlightColorList = function() return { "swatch red", "swatch custom1" } end
        menu.buttons[1][1].callback()
        assert.are.equal(highlight.highlight_colors, shown.values)
        assert.are.equal("swatch custom1", shown.bg_colors[2])

        -- v2026.03 has no ButtonSelector
        ZenSpec.replace("ui/widget/buttonselector", nil)
        package.loaded["ui/widget/buttonselector"] = nil
        package.preload["ui/widget/buttonselector"] = nil
        local dialog_callback
        highlight.showHighlightColorDialog = function(_, callback) dialog_callback = callback end
        saved = nil
        menu.buttons[1][1].callback()
        dialog_callback("red")
        assert.same({ color = "red", extend = true }, saved)
    end)

    it("omits Extend and the save action for an existing highlight", function()
        local dialog_spec
        ZenSpec.replace("ui/widget/buttondialog", {
            new = function(_, spec)
                dialog_spec = spec
                return spec
            end,
        })
        local ReaderHighlight = { onShowHighlightMenu = function() return "stock" end }
        ZenSpec.replace("apps/reader/modules/readerhighlight", ReaderHighlight)
        _G.ZEN_SPEC_PLUGIN = {
            config = {
                features = { highlight_lookup = true },
                highlight_lookup = { allow_unknown_items = true },
            },
        }
        ZenSpec.applyFeature("modules/reader/highlights/menu")

        local extended_index, highlight_text_edited
        local highlight = {
            selected_text = { text = "existing highlight" },
            ui = { handleEvent = function() end },
            translate = function() end,
            onHighlightSearch = function() end,
            _getDialogAnchor = function() return {} end,
            _highlight_buttons = {
                ["01_select"] = function(_, index)
                    return {
                        enabled = not highlight_text_edited,
                        callback = function() extended_index = index end,
                    }
                end,
            },
        }
        ReaderHighlight.onShowHighlightMenu(highlight, 3)

        assert.same({ "lookup.dictionary", "lookup.translate", "lookup.search" }, {
            dialog_spec.buttons[1][1].icon, dialog_spec.buttons[1][2].icon, dialog_spec.buttons[1][3].icon,
        })
        assert.are.equal("zen_highlight_settings", dialog_spec.buttons[1][4].id)
        assert.are.equal(4, #dialog_spec.buttons[1])
        assert.are.equal(1, #dialog_spec.buttons)
        assert.is_nil(extended_index)

        highlight_text_edited = true
        ReaderHighlight.onShowHighlightMenu(highlight, 3)
        assert.are.equal(4, #dialog_spec.buttons[1])
    end)

    it("anchors the highlight menu outside the selected text", function()
        local dialog_spec
        ZenSpec.replace("ui/size", { padding = { small = 4 } })
        ZenSpec.replace("ui/widget/buttondialog", {
            new = function(_, spec)
                dialog_spec = spec
                spec.getContentSize = function() return { w = 200 } end
                return spec
            end,
        })
        local ReaderHighlight = { onShowHighlightMenu = function() end }
        ZenSpec.replace("apps/reader/modules/readerhighlight", ReaderHighlight)
        _G.ZEN_SPEC_PLUGIN = {
            config = { features = { highlight_lookup = true }, highlight_lookup = {} },
        }
        ZenSpec.applyFeature("modules/reader/highlights/menu")

        local highlight = {
            selected_text = {
                text = "selected",
                sboxes = { { y = 300, h = 20 }, { y = 100, h = 20 } },
            },
            screen_w = 600,
            screen_h = 800,
            ui = { handleEvent = function() end },
            onClose = function() end,
            translate = function() end,
            onHighlightSearch = function() end,
        }
        ReaderHighlight.onShowHighlightMenu(highlight)

        local anchor, prefers_below = dialog_spec.anchor()
        assert.same({ x = 200, y = 96, w = 0, h = 228 }, anchor)
        assert.is_true(prefers_below)

        highlight.selected_text.sboxes = { { y = 650, h = 20 }, { y = 700, h = 20 } }
        anchor, prefers_below = dialog_spec.anchor()
        assert.same({ x = 200, y = 646, w = 0, h = 78 }, anchor)
        assert.is_false(prefers_below)
    end)

    it("shows recognized highlight plugins by default and honors their toggles", function()
        local dialog_spec
        ZenSpec.replace("ui/widget/buttondialog", {
            new = function(_, spec)
                dialog_spec = spec
                return spec
            end,
        })
        local ReaderHighlight = { onShowHighlightMenu = function() return "stock" end }
        ZenSpec.replace("apps/reader/modules/readerhighlight", ReaderHighlight)
        _G.ZEN_SPEC_PLUGIN = {
            config = {
                features = { highlight_lookup = true },
                highlight_lookup = { show_koassistant = false },
            },
        }
        ZenSpec.applyFeature("modules/reader/highlights/menu")

        local highlight = {
            selected_text = { text = "plugins" },
            ui = { handleEvent = function() end },
            onClose = function() end,
            translate = function() end,
            onHighlightSearch = function() end,
            _getDialogAnchor = function() return {} end,
            _highlight_buttons = {
                xray_lookup = function() return { text = "X-Ray" } end,
                koassistant_dialog = function() return { text = "Chat/Action (KOA)" } end,
                unrelated = function() return { text = "Other" } end,
            },
        }
        ReaderHighlight.onShowHighlightMenu(highlight)
        assert.are.equal("X-Ray", dialog_spec.buttons[2][1].text)
        assert.are.equal(2, #dialog_spec.buttons)

        _G.ZEN_SPEC_PLUGIN.config.highlight_lookup.show_xray = false
        _G.ZEN_SPEC_PLUGIN.config.highlight_lookup.show_koassistant = true
        ReaderHighlight.onShowHighlightMenu(highlight)
        assert.are.equal("Chat/Action (KOA)", dialog_spec.buttons[2][1].text)
        assert.are.equal(2, #dialog_spec.buttons)

        _G.ZEN_SPEC_PLUGIN.config.dict_quick_lookup = { allow_unknown_items = true }
        ReaderHighlight.onShowHighlightMenu(highlight)
        assert.are.equal(1, #dialog_spec.buttons[2])

        -- A new selection keeps other items behind More.
        _G.ZEN_SPEC_PLUGIN.config.highlight_lookup.allow_unknown_items = true
        local closed
        package.loaded["ui/uimanager"].close = function(_, widget) closed = widget end
        setmetatable(highlight, { __index = ReaderHighlight })
        ReaderHighlight.onShowHighlightMenu(highlight)
        assert.are.equal(1, #dialog_spec.buttons[2])
        local main, more = dialog_spec, dialog_spec.buttons[1][#dialog_spec.buttons[1]]
        assert.are.equal("zen_highlight_more", more.id)
        -- Plugins like X-Ray wrap the instance method with a fixed arity.
        highlight.onShowHighlightMenu = function(this, index) return ReaderHighlight.onShowHighlightMenu(this, index) end
        more.callback()
        assert.are.equal(main, closed)
        assert.are.equal(1, #dialog_spec.buttons)
        assert.are.equal(1, #dialog_spec.buttons[1])
        assert.are.equal("Other", dialog_spec.buttons[1][1].text)

        -- An existing highlight's menu is already its More section.
        ReaderHighlight.onShowHighlightMenu(highlight, 3)
        assert.are.same({ "Chat/Action (KOA)", "Other" }, {
            dialog_spec.buttons[2][1].text,
            dialog_spec.buttons[2][2].text,
        })

        -- AI Dictionary actions sit under the icon row with X-Ray, without opting in to other items.
        local config = _G.ZEN_SPEC_PLUGIN.config.highlight_lookup
        config.show_xray, config.allow_unknown_items = true, false
        highlight._highlight_buttons = {
            xray_lookup = function() return { text = "X-Ray" } end,
            aidictionary_1 = function() return { text = "AI Explain" } end,
            aidictionary_3 = function() return { text = "AI Dictionary" } end,
        }
        ReaderHighlight.onShowHighlightMenu(highlight)
        assert.are.same({ "AI Explain", "AI Dictionary", "X-Ray" }, {
            dialog_spec.buttons[2][1].text,
            dialog_spec.buttons[2][2].text,
            dialog_spec.buttons[3][1].text,
        })

        config.show_aidictionary = false
        ReaderHighlight.onShowHighlightMenu(highlight)
        assert.are.equal("X-Ray", dialog_spec.buttons[2][1].text)
        assert.are.equal(2, #dialog_spec.buttons)
    end)

    it("turns dictionary buttons into the configured icon row", function()
        local translated
        local original = {
            { { id = "highlight", callback = function() end }, { id = "wikipedia" } },
            { { id = "search" }, { id = "third_party", text = "Extra" } },
        }
        local DictQuickLookup = {
            buildButtonLayout = function() return original end,
        }
        ZenSpec.replace("ui/widget/dictquicklookup", DictQuickLookup)
        ZenSpec.replace("apps/reader/modules/readerhighlight", {})
        ZenSpec.replace("ui/translator", {
            showTranslation = function(_, word, is_quick_lookup)
                translated = { word, is_quick_lookup }
            end,
        })
        _G.ZEN_SPEC_PLUGIN = {
            config = {
                features = { dict_quick_lookup = true },
                dict_quick_lookup = { allow_unknown_items = true, show_wikipedia = true },
            },
        }
        ZenSpec.applyFeature("modules/reader/dict_quick_lookup")

        local result = DictQuickLookup.buildButtonLayout({
            highlight = {},
            lookupword = "deterministic",
        })
        assert.same({
            "lookup.highlight", "lookup.wikipedia", "lookup.translate", "lookup.search",
        }, (function()
            local icons = {}
            for _i, button in ipairs(result[1]) do icons[#icons + 1] = button.icon end
            return icons
        end)())
        assert.are.equal("third_party", result[2][1].id)
        assert.are.equal("Extra", result[2][1].text)
        result[1][3].callback()
        assert.same({ "deterministic", true }, translated)
    end)

    it("closes the dictionary popup on swipe unless switching dictionaries", function()
        local Geom = require("ui/geometry")
        local DictQuickLookup = { onSwipe = function() return "stock" end }
        function DictQuickLookup:onClose() return "closed" end
        ZenSpec.replace("ui/widget/dictquicklookup", DictQuickLookup)
        ZenSpec.replace("apps/reader/modules/readerhighlight", {})
        ZenSpec.replace("ui/translator", {})
        _G.ZEN_SPEC_PLUGIN = { config = { features = {}, dict_quick_lookup = { swipe_to_close = true } } }
        ZenSpec.applyFeature("modules/reader/dict_quick_lookup")

        local widget = setmetatable({
            dict_frame = { dimen = Geom:new{ x = 0, y = 100, w = 100, h = 100 } },
            definition_widget = { dimen = Geom:new{ x = 0, y = 120, w = 100, h = 50 } },
            results = { {}, {} },
        }, { __index = DictQuickLookup })
        local function swipe(direction, x, y)
            return widget:onSwipe(nil, { direction = direction, pos = Geom:new{ x = x, y = y, w = 0, h = 0 } })
        end

        assert.are.equal("closed", swipe("south", 50, 110))
        assert.are.equal("stock", swipe("west", 50, 140)) -- next dictionary
        assert.are.equal("closed", swipe("west", 50, 190))
        assert.are.equal("stock", swipe("north", 50, 110))
        assert.are.equal("stock", swipe("south", 50, 50)) -- outside the popup
        widget.results = { {} }
        assert.are.equal("closed", swipe("east", 50, 140))
        _G.ZEN_SPEC_PLUGIN.config.dict_quick_lookup.swipe_to_close = nil -- off by default
        assert.are.equal("stock", swipe("south", 50, 110))
    end)

    it("recognizes localized id-less vocabulary buttons on the new API", function()
        local translated_label = "添加到生词本"
        ZenSpec.replace("gettext", function(text)
            if text == "Add to vocabulary builder" then return translated_label end
            return text
        end)
        local DictQuickLookup = {
            buildButtonLayout = function()
                return {
                    { { id = "highlight", callback = function() end }, { id = "search" } },
                    { { text = translated_label } },
                }
            end,
        }
        ZenSpec.replace("ui/widget/dictquicklookup", DictQuickLookup)
        ZenSpec.replace("apps/reader/modules/readerhighlight", {})
        ZenSpec.replace("ui/translator", {})
        _G.ZEN_SPEC_PLUGIN = {
            config = {
                features = { dict_quick_lookup = true },
                highlight_lookup = {},
            },
        }
        ZenSpec.applyFeature("modules/reader/dict_quick_lookup")

        local events = {}
        local result = DictQuickLookup.buildButtonLayout({
            highlight = {},
            lookupword = "本",
            ui = { handleEvent = function(_, event) events[#events + 1] = event end },
        })
        assert.are.equal("vocabulary", result[1][2].id)
        assert.are.equal("lookup.vocab", result[1][2].icon)
        assert.are.equal(1, #result)
        result[1][2].callback()
        assert.are.equal("WordLookedUp", events[1].name)
        assert.are.equal("本", events[1].args[1])
    end)

    it("shows recognized dictionary plugins by default and honors their toggles", function()
        local original = {
            { { id = "highlight", callback = function() end }, { id = "search" } },
            {
                { id = "xray_lookup", text = "X-Ray" },
                { id = "koassistant_dict_01_explain", text = "Explain (KOA)" },
                { id = "third_party", text = "Other" },
            },
        }
        local DictQuickLookup = { buildButtonLayout = function() return original end }
        ZenSpec.replace("ui/widget/dictquicklookup", DictQuickLookup)
        ZenSpec.replace("apps/reader/modules/readerhighlight", {})
        ZenSpec.replace("ui/translator", {})
        _G.ZEN_SPEC_PLUGIN = {
            config = {
                features = { dict_quick_lookup = true },
                dict_quick_lookup = { show_koassistant = false },
            },
        }
        ZenSpec.applyFeature("modules/reader/dict_quick_lookup")

        local result = DictQuickLookup.buildButtonLayout({ highlight = {} })
        assert.are.equal("xray_lookup", result[2][1].id)
        assert.are.equal(2, #result)

        _G.ZEN_SPEC_PLUGIN.config.dict_quick_lookup.show_xray = false
        _G.ZEN_SPEC_PLUGIN.config.dict_quick_lookup.show_koassistant = true
        result = DictQuickLookup.buildButtonLayout({ highlight = {} })
        assert.are.equal("koassistant_dict_01_explain", result[2][1].id)
        assert.are.equal(2, #result)

        _G.ZEN_SPEC_PLUGIN.config.highlight_lookup = { allow_unknown_items = true }
        result = DictQuickLookup.buildButtonLayout({ highlight = {} })
        assert.are.equal(2, #result)

        _G.ZEN_SPEC_PLUGIN.config.dict_quick_lookup.allow_unknown_items = true
        result = DictQuickLookup.buildButtonLayout({ highlight = {} })
        assert.are.equal("third_party", result[3][1].id)
    end)

    it("preserves id-less X-Ray and KOAssistant buttons on the legacy API", function()
        local ReaderHighlight = {}
        local original = {
            { { id = "highlight", callback = function() end }, { id = "search" } },
        }
        local DictQuickLookup = {
            init = function(self)
                local buttons = {
                    { original[1][1], original[1][2] },
                }
                self.ui:handleEvent({
                    handler = "onDictButtonsReady",
                    args = { self, buttons },
                })
                self.final_buttons = buttons
            end,
        }
        ZenSpec.replace("ui/widget/dictquicklookup", DictQuickLookup)
        ZenSpec.replace("apps/reader/modules/readerhighlight", ReaderHighlight)
        ZenSpec.replace("ui/translator", {})
        _G.ZEN_SPEC_PLUGIN = {
            config = {
                features = { dict_quick_lookup = true },
                dict_quick_lookup = { show_koassistant = false },
            },
        }
        ZenSpec.applyFeature("modules/reader/dict_quick_lookup")

        local lookup = {
            lookupword = "plugins",
            highlight = {},
            ui = {
                handleEvent = function(_, event)
                    ReaderHighlight.onDictButtonsReady(
                        {}, event.args[1], event.args[2])
                    table.insert(event.args[2], {
                        { text = "X-Ray" },
                        { text = "Explain (KOA)" },
                        { text = "Other" },
                    })
                end,
            },
        }
        DictQuickLookup.init(lookup)
        assert.are.equal("X-Ray", lookup.final_buttons[2][1].text)
        assert.are.equal(2, #lookup.final_buttons)

        _G.ZEN_SPEC_PLUGIN.config.dict_quick_lookup.show_xray = false
        _G.ZEN_SPEC_PLUGIN.config.dict_quick_lookup.show_koassistant = true
        DictQuickLookup.init(lookup)
        assert.are.equal("Explain (KOA)", lookup.final_buttons[2][1].text)
        assert.are.equal(2, #lookup.final_buttons)
    end)

    it("recognizes localized id-less vocabulary buttons on the legacy API", function()
        local translated_label = "添加到生词本"
        ZenSpec.replace("gettext", function(text)
            if text == "Add to vocabulary builder" then return translated_label end
            return text
        end)
        local ReaderHighlight = {}
        local DictQuickLookup = {
            init = function(self)
                local buttons = {
                    { { id = "highlight", callback = function() end }, { id = "search" } },
                }
                self.ui:handleEvent({
                    handler = "onDictButtonsReady",
                    args = { self, buttons },
                })
                self.final_buttons = buttons
            end,
        }
        ZenSpec.replace("ui/widget/dictquicklookup", DictQuickLookup)
        ZenSpec.replace("apps/reader/modules/readerhighlight", ReaderHighlight)
        ZenSpec.replace("ui/translator", {})
        _G.ZEN_SPEC_PLUGIN = {
            config = {
                features = { dict_quick_lookup = true },
                highlight_lookup = {},
            },
        }
        ZenSpec.applyFeature("modules/reader/dict_quick_lookup")

        local lookup = {
            lookupword = "本",
            highlight = {},
            ui = {
                handleEvent = function(_, event)
                    ReaderHighlight.onDictButtonsReady(
                        {}, event.args[1], event.args[2])
                    table.insert(event.args[2], { { text = translated_label } })
                end,
            },
        }
        DictQuickLookup.init(lookup)
        assert.are.equal(1, #lookup.final_buttons)
        assert.are.equal("vocabulary", lookup.final_buttons[1][2].id)
        assert.are.equal("lookup.vocab", lookup.final_buttons[1][2].icon)
    end)

    it("toggles an existing dictionary highlight off and closes the lookup", function()
        local original_adds, deleted, closes = 0, nil, 0
        local DictQuickLookup = {
            buildButtonLayout = function()
                return { { { id = "highlight", callback = function() original_adds = original_adds + 1 end } } }
            end,
        }
        ZenSpec.replace("ui/widget/dictquicklookup", DictQuickLookup)
        ZenSpec.replace("apps/reader/modules/readerhighlight", {})
        ZenSpec.replace("ui/translator", {})
        _G.ZEN_SPEC_PLUGIN = {
            config = { features = { dict_quick_lookup = true }, highlight_lookup = {} },
        }
        ZenSpec.applyFeature("modules/reader/dict_quick_lookup")

        local lookup = {
            highlight = {
                selected_text = { pos0 = "a", pos1 = "b" },
                ui = { rolling = {}, annotation = { annotations = {
                    { drawer = "lighten", pos0 = "a", pos1 = "b" },
                } } },
                deleteHighlight = function(_, index) deleted = index end,
            },
            onClose = function() closes = closes + 1 end,
        }
        local result = DictQuickLookup.buildButtonLayout(lookup)
        result[1][1].callback()
        assert.are.equal(1, deleted)
        assert.are.equal(0, original_adds)
        assert.are.equal(1, closes)
    end)
end)
