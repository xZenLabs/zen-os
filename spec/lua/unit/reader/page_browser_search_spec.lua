-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Page browser: book search and its results.
describe("page browser entry", function()
    local ctx = require("fixtures/page_browser")()
    -- Results lists load the real modal close: give it the widget fakes the other parts install.
    before_each(function() ctx.install_widget_dependencies({ new = function(_self, spec) return spec end }) end)

    it("leaves KOReader reader search untouched when Zen Search is disabled", function()
        local stock_show = function() return "stock" end
        local stock_search = function() return "search" end
        local stock_results = function() return "results" end
        local ReaderSearch = {
            onShowFulltextSearchInput = stock_show,
            search = stock_search,
            onShowFindAllResults = stock_results,
        }
        ZenSpec.replace("apps/reader/modules/readersearch", ReaderSearch)
        ZenSpec.replace("apps/reader/modules/readermenu", { initGesListener = function() end })
        ZenSpec.replace("apps/reader/modules/readerconfig", { onSwipeShowConfigMenu = function() end })
        _G.ZEN_SPEC_PLUGIN = {
            config = { features = { page_browser = false, search = false } },
        }

        ZenSpec.applyFeature("modules/reader/page_browser")
        ctx.expect(ReaderSearch.onShowFulltextSearchInput == stock_show)
        ctx.expect(ReaderSearch.search == stock_search)
        ctx.expect(ReaderSearch.onShowFindAllResults == stock_results)
    end)

    it("preserves KOReader search-type tables for whole-word searches", function()
        local search_call = {}
        local find_all_call = {}
        local default_search_type = { flags = 0x00FF, regex = false, text = "default" }
        local original_search = function(_, pattern, origin, search_type, case_insensitive)
            search_call = {
                pattern = pattern,
                origin = origin,
                search_type = search_type,
                case_insensitive = case_insensitive,
            }
        end
        local ReaderSearch = {
            default_search_type = default_search_type,
            ui = { document = { checkRegex = function() return 0 end } },
            search = original_search,
            findAllText = function(self, pattern)
                find_all_call = {
                    pattern = pattern,
                    search_type = self.current_search_type,
                }
            end,
        }
        ZenSpec.replace("apps/reader/modules/readersearch", ReaderSearch)
        ZenSpec.replace("apps/reader/modules/readermenu", { initGesListener = function() end })
        ZenSpec.replace("apps/reader/modules/readerconfig", { onSwipeShowConfigMenu = function() end })
        _G.ZEN_SPEC_PLUGIN = {
            config = {
                features = { page_browser = false },
                search = { substring = false },
            },
        }
        ZenSpec.applyFeature("modules/reader/page_browser")

        ctx.expect(ReaderSearch.search ~= original_search)
        ReaderSearch:search("red", 0, default_search_type, true)
        ctx.expect(search_call.pattern == "\\b" .. "red" .. "\\b")
        ctx.expect(search_call.origin == 0 and search_call.case_insensitive == true)
        ctx.expect(search_call.search_type ~= default_search_type)
        ctx.expect(search_call.search_type.flags == default_search_type.flags)
        ctx.expect(search_call.search_type.text == default_search_type.text)
        ctx.expect(search_call.search_type.regex == true and default_search_type.regex == false)

        ReaderSearch:search("red", 0, nil, true)
        ctx.expect(type(search_call.search_type) == "table")
        ctx.expect(search_call.search_type.regex == true)

        ReaderSearch.current_search_type = default_search_type
        ReaderSearch:findAllText("red")
        ctx.expect(find_all_call.pattern == "\\b" .. "red" .. "\\b")
        ctx.expect(find_all_call.search_type ~= default_search_type)
        ctx.expect(find_all_call.search_type.regex == true)
        ctx.expect(ReaderSearch.current_search_type == default_search_type)
    end)

    it("keeps KOReader book-search results with word context", function()
        local results = {
            { matched_text = "river", matched_word_prefix = "", matched_word_suffix = "s" },
            { matched_text = "river", matched_word_prefix = "a", matched_word_suffix = "" },
        }
        local shown_results
        local ReaderSearch = {
            findall_results = results,
            onShowFindAllResults = function(self)
                shown_results = self.findall_results
            end,
        }
        ZenSpec.replace("apps/reader/modules/readersearch", ReaderSearch)
        ZenSpec.replace("apps/reader/modules/readermenu", { initGesListener = function() end })
        ZenSpec.replace("apps/reader/modules/readerconfig", { onSwipeShowConfigMenu = function() end })
        _G.ZEN_SPEC_PLUGIN = {
            config = {
                features = { page_browser = false },
                search = { substring = false },
            },
        }
        ZenSpec.applyFeature("modules/reader/page_browser")

        ReaderSearch:onShowFindAllResults(true)
        ctx.expect(shown_results == results and #shown_results == 2)
    end)

    it("uses native whole-word boundaries for fixed-layout document searches", function()
        local search_call = {}
        local find_all_call = {}
        local default_search_type = { flags = 0x00FF, regex = false }
        local ReaderSearch = {
            default_search_type = default_search_type,
            current_search_type = default_search_type,
            ui = { document = {} },
            search = function(_, pattern, origin, search_type, case_insensitive)
                search_call = {
                    pattern = pattern,
                    origin = origin,
                    search_type = search_type,
                    case_insensitive = case_insensitive,
                }
            end,
            findAllText = function(_, pattern)
                find_all_call.pattern = pattern
            end,
        }
        ZenSpec.replace("apps/reader/modules/readersearch", ReaderSearch)
        ZenSpec.replace("apps/reader/modules/readermenu", { initGesListener = function() end })
        ZenSpec.replace("apps/reader/modules/readerconfig", { onSwipeShowConfigMenu = function() end })
        _G.ZEN_SPEC_PLUGIN = {
            config = {
                features = { page_browser = false },
                search = { substring = false },
            },
        }
        ZenSpec.applyFeature("modules/reader/page_browser")

        ReaderSearch:search("red", 0, default_search_type, true)
        ctx.expect(search_call.pattern == " red ")
        ctx.expect(search_call.origin == 0 and search_call.case_insensitive == true)
        ctx.expect(search_call.search_type == default_search_type)

        ReaderSearch:findAllText("red")
        ctx.expect(find_all_call.pattern == " red ")
        ctx.expect(ReaderSearch.current_search_type == default_search_type)
    end)

    it("adds book-search navigation arrows and supports hardware Back", function()
        local search_directions = {}
        local ReaderSearch = {
            searchCallback = function(_, direction)
                table.insert(search_directions, direction)
            end,
        }
        local close_button = { name = "close" }
        local input_widget = {
            name = "input",
            keyboard = {
                key_events = { Close = { { "Back" } } },
            },
        }
        local search_button = { name = "search" }
        local dialog
        local InputDialog = {
            onTap = function() end,
            new = function(_, spec)
                dialog = spec
                dialog.title_bar = {}
                dialog._input_widget = input_widget
                dialog.layout = { { input_widget }, { search_button } }
                dialog.selected = { x = 1, y = 1 }
                dialog.isKeyboardVisible = function() return false end
                dialog.onShowKeyboard = function() end
                return dialog
            end,
        }
        local closes, shown_dialog = 0, nil
        ZenSpec.fake("device")
        ZenSpec.replace("apps/reader/modules/readersearch", ReaderSearch)
        ZenSpec.replace("apps/reader/modules/readermenu", { initGesListener = function() end })
        ZenSpec.replace("apps/reader/modules/readerconfig", { onSwipeShowConfigMenu = function() end })
        ZenSpec.replace("ui/widget/inputdialog", InputDialog)
        ZenSpec.fake("ui/uimanager", {
            close = function(_, closed)
                ctx.expect(closed == dialog)
                closes = closes + 1
            end,
            show = function(_, widget) shown_dialog = widget end,
        })
        ZenSpec.replace("common/ui/icons/icon_utils", {
            resolveIcon = function(_, name) return "/icons/" .. name .. ".svg" end,
            resolveLocalIcon = function(_, name) return "/local-icons/" .. name .. ".svg" end,
        })
        ZenSpec.replace("common/ui/zen_modal_close", {
            installDialog = function(target, callback)
                close_button.callback = callback
                target.title_bar.right_button = close_button
                table.insert(target.layout, 1, { close_button })
                target.selected.y = target.selected.y + 1
                return close_button
            end,
        })
        _G.ZEN_SPEC_PLUGIN = { config = { features = { page_browser = false } } }
        ZenSpec.applyFeature("modules/reader/page_browser")

        ReaderSearch:onShowFulltextSearchInput("needle")
        ctx.expect(shown_dialog == dialog)
        ctx.expect(dialog.title_bar.left_button == nil)
        ctx.expect(dialog.title_bar.right_button == close_button)
        local buttons = dialog.buttons[1]
        ctx.expect(#buttons == 3)
        ctx.expect(buttons[1].text == "◀" and buttons[1].width == 56)
        ctx.expect(buttons[2].is_enter_default == true)
        ctx.expect(buttons[3].text == "▶" and buttons[3].width == 56)
        buttons[1].callback()
        buttons[3].callback()
        ctx.expect(search_directions[1] == 1 and search_directions[2] == 0)
        ctx.expect(dialog.layout[1][1] == close_button)
        ctx.expect(dialog.layout[2][1] == input_widget)
        ctx.expect(dialog.selected.x == 1 and dialog.selected.y == 2)

        ctx.expect(dialog:onCloseDialog() == true)
        ctx.expect(closes == 1)
        ctx.expect(input_widget.keyboard.key_events.Close == nil)
        ctx.expect(input_widget.keyboard.key_events.ZenCloseSearchDialog.event == "ZenCloseSearchDialog")
        ctx.expect(input_widget.keyboard:onZenCloseSearchDialog() == true)
        ctx.expect(closes == 2)

        close_button.callback()
        ctx.expect(closes == 3)
    end)

    it("opens page-browser searches as a results list that closes the browser on pick", function()
        local order = {}
        local page_browser = { onClose = function(_, all) table.insert(order, all and "close_all" or "close") end }
        local menu
        local ReaderSearch = {
            _zen_page_browser = page_browser,
            onShowFindAllResults = function(self)
                menu = {
                    dimen = { h = 800 }, [1] = {},
                    onMenuChoice = function(_, item) table.insert(order, "goto:" .. item.idx) end,
                }
                self.result_menu = menu
            end,
        }
        local dialog
        ZenSpec.replace("apps/reader/modules/readersearch", ReaderSearch)
        ZenSpec.replace("apps/reader/modules/readermenu", { initGesListener = function() end })
        ZenSpec.replace("apps/reader/modules/readerconfig", { onSwipeShowConfigMenu = function() end })
        ZenSpec.replace("ui/widget/inputdialog", {
            onTap = function() end,
            new = function(_, spec)
                dialog = spec
                spec.title_bar = {}
                spec.onShowKeyboard = function() end
                return spec
            end,
        })
        ZenSpec.fake("ui/uimanager", {
            isWidgetShown = function(_, widget) return widget == menu end,
        })
        ZenSpec.replace("common/ui/zen_modal_close", { installDialog = function() end })
        _G.ZEN_SPEC_PLUGIN = { config = { features = { page_browser = false } } }
        ZenSpec.applyFeature("modules/reader/page_browser")

        ReaderSearch:onShowFulltextSearchInput("needle")
        ctx.expect(#dialog.buttons[1] == 1 and dialog.buttons[1][1].is_enter_default == true)

        ReaderSearch:onShowFindAllResults(true)
        menu:onMenuChoice({ idx = 3 })
        ctx.expect(order[1] == "close_all" and order[2] == "goto:3")
    end)

    it("makes both book-search result header buttons reachable on non-touch devices", function()
        local left_button = { name = "menu" }
        local right_button = { name = "close" }
        local first_result = { name = "first" }
        local second_result = { name = "second" }
        local focus_moves, presses = {}, 0
        local menu = {
            dimen = { h = 800 },
            [1] = {},
            selected = { x = 1, y = 1 },
            title_bar = {
                generateHorizontalLayout = function()
                    return { { left_button, right_button } }
                end,
            },
            close_callback = function() end,
            updateItems = function(self)
                self.layout = { { first_result }, { second_result } }
                self.selected = { x = 1, y = 1 }
                self:mergeTitleBarIntoLayout()
            end,
            onFocusMove = function(_, args)
                focus_moves[#focus_moves + 1] = args
                return true
            end,
            onPress = function()
                presses = presses + 1
                return true
            end,
        }
        local ReaderSearch = {
            onShowFindAllResults = function(self)
                self.result_menu = menu
            end,
        }
        ZenSpec.fake("device", {
            hasDPad = function() return true end,
        })
        ZenSpec.replace("apps/reader/modules/readersearch", ReaderSearch)
        ZenSpec.replace("apps/reader/modules/readermenu", { initGesListener = function() end })
        ZenSpec.replace("apps/reader/modules/readerconfig", { onSwipeShowConfigMenu = function() end })
        ZenSpec.replace("ui/widget/inputdialog", { onTap = function() end })
        ZenSpec.fake("ui/uimanager", {
            isWidgetShown = function(_, shown_menu) return shown_menu == menu end,
        })
        _G.ZEN_SPEC_PLUGIN = { config = { features = { page_browser = false } } }
        ZenSpec.applyFeature("modules/reader/page_browser")

        ReaderSearch:onShowFindAllResults(true)
        ctx.expect(menu.layout[1][1] == left_button and menu.layout[1][2] == right_button)
        ctx.expect(menu.layout[2][1] == first_result)
        ctx.expect(menu.selected.x == 1 and menu.selected.y == 2)

        local function key(name)
            return {
                match = function(_, sequence) return sequence[1] == name end,
            }
        end
        ctx.expect(menu:onKeyPress(key("Up")) == true)
        ctx.expect(menu:onKeyPress(key("Right")) == true)
        ctx.expect(menu:onKeyPress(key("Return")) == true)
        ctx.expect(menu:onKeyRepeat(key("Left")) == true)
        ctx.expect(focus_moves[1][2] == -1)
        ctx.expect(focus_moves[2][1] == 1)
        ctx.expect(focus_moves[3][1] == -1)
        ctx.expect(presses == 1)
    end)
end)
