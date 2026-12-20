-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("file manager status bar visibility", function()
    local FileManager
    local UIManager
    local NetworkMgr
    local original_modules
    local original_plugin
    local original_status_builder
    local created_text_widgets

    local function replace(name, module)
        original_modules[name] = { value = package.loaded[name] }
        ZenSpec.replace(name, module)
    end

    -- Row containers that keep their values; sized ones report their dimen. Call before applying.
    local function stub_row_widgets()
        local Container = {
            new = function(_self, values)
                values = values or {}
                values.getSize = values.getSize or function(self) return self.dimen or { w = 0, h = 0 } end
                return values
            end,
        }
        replace("ui/geometry", { new = function(_self, values) return values end })
        for _i, name in ipairs({ "ui/gesturerange", "ui/widget/horizontalgroup", "ui/widget/horizontalspan",
                "ui/widget/overlapgroup", "ui/widget/container/leftcontainer",
                "ui/widget/container/centercontainer", "ui/widget/container/rightcontainer",
                "ui/widget/container/inputcontainer" }) do
            replace(name, Container)
        end
    end

    local function status_paths(home_locked)
        replace("common/core/paths", {
            getHomeDir = function() return "/library" end,
            normPath = function(path) return path end,
            isHomeLocked = function() return home_locked end,
        })
    end

    -- An embedded row showing only the given items, on its left.
    local function render_row(status_api, order)
        local config = _G.ZEN_SPEC_PLUGIN.config.status_bar
        config.left_order, config.center_order, config.right_order = order, {}, {}
        return status_api.buildStatusRow(600, { bold_text = false })
    end

    -- The widgets of those items, or nil when none show.
    local function render_items(status_api, order)
        return render_row(status_api, order)[1][1][2]
    end

    -- A row value's NUL-separated fields; raw NULs in a failure message would break the JUnit report.
    local function fields(value)
        local out = {}
        for part in (value .. "\0"):gmatch("(.-)%z") do out[#out + 1] = part end
        return out
    end

    local function title_bar(height, dimen)
        local function item(h)
            return { getSize = function() return { w = 600, h = h } end }
        end
        local title_group = { item(height or 1), item(1), item(1), item(1) }
        function title_group:resetLayout() end
        return {
            dimen = dimen,
            title_group = title_group,
            titlebar_height = 4,
            width = 600,
            button_padding = 0,
        }
    end

    before_each(function()
        FileManager = {}
        UIManager = { _window_stack = {} }
        original_modules = {}
        original_plugin = rawget(_G, "ZEN_SPEC_PLUGIN")
        original_status_builder = rawget(_G, "__ZENOS_BUILD_STATUS_ROW")
        created_text_widgets = {}

        replace("ui/bidi", {})
        replace("device", {
            screen = {
                getWidth = function() return 600 end,
                getHeight = function() return 800 end,
                scaleBySize = function(_, value) return value end,
            },
        })
        replace("apps/filemanager/filemanager", FileManager)
        replace("ui/font", {
            sizemap = { xx_smallinfofont = 14 },
            getFace = function(_, _name, size) return { size = size } end,
        })
        replace("ui/geometry", {})
        replace("ui/widget/horizontalgroup", {
            new = function(_, values) return values or {} end,
        })
        replace("ui/widget/horizontalspan", {})
        replace("ui/widget/container/leftcontainer", {})
        NetworkMgr = {
            wifi_on = true,
            connected = true,
            isWifiOn = function(self) return self.wifi_on end,
            isConnected = function(self) return self.connected end,
        }
        replace("ui/network/manager", NetworkMgr)
        replace("common/device/wifi_state", ZenSpec.uncachedWifiState())
        replace("common/ui/battery_icon", { stateKey = function() return "B" end })
        replace("ui/widget/overlapgroup", {})
        replace("ui/widget/container/rightcontainer", {})
        local TextWidget = {}
        function TextWidget:new(values)
            created_text_widgets[#created_text_widgets + 1] = values
            return values
        end
        function TextWidget:extend()
            return setmetatable({}, { __index = self })
        end
        replace("ui/widget/textwidget", TextWidget)
        replace("ui/widget/imagewidget", {
            new = function(_, values) return values end,
        })
        replace("ui/uimanager", UIManager)
        replace("ffi/blitbuffer", {
            ColorRGB32 = function() return 0 end,
            COLOR_DARK_GRAY = 0,
        })
        replace("ui/widget/linewidget", {})
        replace("ui/size", {})
        replace("ui/widget/verticalgroup", {})
        replace("common/core/clock_timer", {})
        replace("common/ui/fonts/library_font", {
            getFace = function(size) return { size = size } end,
        })
        replace("common/core/date_format", {
            format = function() return "August 8th" end,
        })
        replace("common/core/utils", { deepcopy = function(value) return value end })
        replace("common/core/paths", {})
        replace("common/core/shared_state", {
            register = function() end,
            registerLoader = function() end,
        })
        replace("common/ui/status_bar_registry", {})
        replace("common/ui/background", {})
        replace("modules/interface/bluetooth/bluetooth", {
            getState = function() end,
            getCachedState = function() end,
        })
        replace("common/ui/icons/inline_icon_map", {})
        replace("ui/rendertext", {})
        replace("gettext", setmetatable({
            pgettext = function(_, text) return text end,
        }, {
            __call = function(_, text) return text end,
        }))
        replace("common/core/zen_logger", {
            new = function()
                return { dbg = function() end, info = function() end, warn = function() end }
            end,
        })
        replace("ui/widget/menu", {})
        replace("ui/widget/touchmenu", {})
        original_modules["common/ui/color_text_widget"] = {
            value = package.loaded["common/ui/color_text_widget"],
        }
        ZenSpec.unload("common/ui/color_text_widget")
        original_modules["modules/library/status_bar"] = {
            value = package.loaded["modules/library/status_bar"],
        }
        ZenSpec.unload("modules/library/status_bar")
        _G.ZEN_SPEC_PLUGIN = {
            config = {
                features = { status_bar = true },
                status_bar = {},
            },
        }
    end)

    after_each(function()
        for name, saved in pairs(original_modules) do
            package.loaded[name] = saved.value
        end
        _G.ZEN_SPEC_PLUGIN = original_plugin
        _G.__ZENOS_BUILD_STATUS_ROW = original_status_builder
    end)

    it("renders the configured date item", function()
        local status_api
        local SharedState = require("common/core/shared_state")
        SharedState.register = function(_plugin, api) status_api = api end
        stub_row_widgets()
        ZenSpec.applyFeature("modules/library/status_bar")

        local group = render_items(status_api, { "date" })

        assert.are.equal(1, #group)
        assert.are.equal("August 8th", group[1].text)
        assert.are.equal("August 8th", created_text_widgets[1].text)
    end)

    it("drops the items nearest the middle when an embedded row is too narrow", function()
        local status_api
        require("common/core/shared_state").register = function(_plugin, api) status_api = api end
        stub_row_widgets()
        replace("ui/widget/horizontalgroup", { new = function(_self, values)
            values = values or {}
            values.getSize = function(self)
                local w = 0
                for _i, child in ipairs(self) do w = w + #(child.text or "") * 10 end
                return { w = w, h = 10 }
            end
            values.free = function() end
            return values
        end })
        ZenSpec.applyFeature("modules/library/status_bar")
        local config = _G.ZEN_SPEC_PLUGIN.config.status_bar
        config.left_order, config.center_order, config.right_order = { "date" }, {}, { "date" }

        local row = status_api.buildStatusRow(150, { padding = 0 })
        assert.is_nil(row[1][1][2])
        assert.are.equal("August 8th", row[2][1][1][1].text)

        row = status_api.buildStatusRow(600, { padding = 0 })
        assert.are.equal("August 8th", row[1][1][2][1].text)
        assert.are.equal("August 8th", row[2][1][1][1].text)
    end)

    it("keeps nested back buttons bound to their own views", function()
        local status_api
        require("common/core/shared_state").register = function(_plugin, api) status_api = api end
        local Button = {
            _doFeedbackHighlight = function() end,
            _undoFeedbackHighlight = function() end,
            getSize = function() return { w = 28, h = 28 } end,
            new = function(self, values) return setmetatable(values, { __index = self }) end,
        }
        replace("ui/widget/button", Button)
        _G.ZEN_SPEC_PLUGIN.config.status_bar = {
            left_order = {}, center_order = {}, right_order = {}, show_bottom_border = false,
        }
        stub_row_widgets()
        ZenSpec.applyFeature("modules/library/status_bar")

        local calls = {}
        local _tag_row, tag_back = status_api.createStatusRowCustomBack(function() calls[#calls + 1] = "tags" end)
        local _series_row, series_back = status_api.createStatusRowCustomBack(
            function() calls[#calls + 1] = "series" end)
        tag_back.callback()
        series_back.callback()

        assert.not_equal(tag_back, series_back)
        assert.are.same({ "tags", "series" }, calls)
        assert.are.equal(Button._doFeedbackHighlight, tag_back._doFeedbackHighlight)
        assert.are.equal(Button._undoFeedbackHighlight, tag_back._undoFeedbackHighlight)
    end)

    it("routes all back hitboxes through the button's tap feedback", function()
        local status_api
        require("common/core/shared_state").register = function(_plugin, api) status_api = api end
        _G.ZEN_SPEC_PLUGIN.config.status_bar = {
            left_order = {}, center_order = {}, right_order = {}, show_bottom_border = false,
        }
        replace("common/core/paths", {
            getHomeDir = function() return "/library" end,
            normPath = function(path) return path end,
            isHomeLocked = function() return false end,
        })
        local Container = {
            new = function(_self, values)
                values.getSize = function(self) return self.dimen or { w = 28, h = 28 } end
                return values
            end,
        }
        for _i, name in ipairs({ "ui/geometry", "ui/gesturerange", "ui/widget/horizontalgroup",
                "ui/widget/horizontalspan", "ui/widget/overlapgroup", "ui/widget/container/leftcontainer",
                "ui/widget/container/centercontainer", "ui/widget/container/inputcontainer" }) do
            replace(name, Container)
        end
        local taps, navigations = 0, 0
        replace("ui/widget/button", {
            new = function(_self, values)
                values.onTapSelectButton = function(self)
                    taps = taps + 1
                    self.callback()
                    return true
                end
                return Container:new(values)
            end,
        })
        UIManager.scheduleIn = function(_self, _delay, callback) callback() end
        ZenSpec.applyFeature("modules/library/status_bar")
        local function navigate() navigations = navigations + 1 end
        local file_manager = { file_chooser = { item_table = {}, onFolderUp = navigate } }
        local row = status_api.createStatusRow("/outside", file_manager)
        assert.is_true(row[#row]:onTapBack())
        assert.is_true(FileManager.handleEvent(file_manager, {
            name = "Gesture", args = { { ges = "tap", pos = { x = 5, y = 40 } } },
        }))
        file_manager._zen_back_tap_zone.callback()
        local custom_row = status_api.createStatusRowCustomBack(navigate)
        assert.is_true(custom_row[#custom_row]:onTapBack())

        assert.are.equal(4, taps)
        assert.are.equal(4, navigations)
    end)

    it("tracks the painted origin of embedded status rows", function()
        local status_api, painted
        require("common/core/shared_state").register = function(_plugin, api) status_api = api end
        local Container = {
            new = function(_self, values) return values or {} end,
        }
        replace("ui/geometry", Container)
        replace("ui/widget/horizontalspan", Container)
        replace("ui/widget/container/leftcontainer", Container)
        replace("ui/widget/overlapgroup", {
            new = function(_self, values)
                values.paintTo = function(_row, _bb, x, y) painted = { x, y } end
                return values
            end,
        })
        _G.ZEN_SPEC_PLUGIN.config.status_bar = { left_order = {}, center_order = {}, right_order = {} }
        ZenSpec.applyFeature("modules/library/status_bar")

        local row = status_api.buildStatusRow(580)
        row:paintTo({}, 10, 60)
        assert.are.same({ 10, 60 }, painted)
        assert.are.same({ x = 10, y = 60, w = 580, h = 16 }, row.dimen)
    end)

    it("tracks the painted origin of bordered embedded status rows", function()
        local status_api, painted
        require("common/core/shared_state").register = function(_plugin, api) status_api = api end
        local Container = {
            new = function(_self, values) return values or {} end,
        }
        replace("ui/geometry", Container)
        replace("ui/widget/horizontalspan", Container)
        replace("ui/widget/container/leftcontainer", Container)
        replace("ui/widget/container/centercontainer", Container)
        replace("ui/widget/linewidget", Container)
        replace("ui/size", { line = { medium = 2 } })
        replace("ui/widget/overlapgroup", Container)
        replace("ui/widget/verticalgroup", {
            new = function(_self, values)
                values.paintTo = function(_row, _bb, x, y) painted = { x, y } end
                return values
            end,
        })
        _G.ZEN_SPEC_PLUGIN.config.status_bar = { left_order = {}, center_order = {}, right_order = {} }
        ZenSpec.applyFeature("modules/library/status_bar")

        local row = status_api.buildStatusRow(580, { show_bottom_border = true })
        row:paintTo({}, 10, 60)
        assert.are.same({ 10, 60 }, painted)
        assert.are.same({ x = 10, y = 60, w = 580, h = 18 }, row.dimen)
    end)

    it("limits embedded refreshes to changed and shifted status items", function()
        local status_api
        require("ui/geometry").new = function(_self, values) return values end
        require("common/core/shared_state").register = function(_plugin, api) status_api = api end
        ZenSpec.applyFeature("modules/library/status_bar")

        local previous = {
            _zen_status_item_values = { date = "same", wifi = "same", battery = "99" },
            _zen_status_item_regions = {
                date = { x = 0, y = 0, w = 10, h = 14 },
                wifi = { x = 20, y = 0, w = 10, h = 14 },
                battery = { x = 50, y = 0, w = 10, h = 14 },
            },
        }
        local current = {
            _zen_status_item_values = { date = "same", wifi = "same", battery = "98" },
            _zen_status_item_regions = {
                date = { x = 0, y = 0, w = 10, h = 14 },
                wifi = { x = 18, y = 0, w = 10, h = 14 },
                battery = { x = 48, y = 0, w = 12, h = 14 },
            },
        }

        local regions = status_api.statusRowRefreshRegions(previous, current)
        table.sort(regions, function(first, second) return first.x < second.x end)

        assert.are.same({
            { x = 18, y = 0, w = 12, h = 14 },
            { x = 48, y = 0, w = 12, h = 14 },
        }, regions)
    end)

    it("flushes only requested titlebar regions", function()
        local status_api
        local painted, dirty, repaints = {}, {}, {}
        require("device").screen.bb = {
            paintRect = function(_self, x, y, w, h)
                painted[#painted + 1] = { x = x, y = y, w = w, h = h }
            end,
        }
        require("common/ui/background").library_path = function() return "" end
        UIManager.widgetRepaint = function(_self, widget, x, y)
            repaints[#repaints + 1] = { widget = widget, x = x, y = y }
        end
        UIManager.setDirty = function(_self, _kind, _refresh, region)
            dirty[#dirty + 1] = region
        end
        require("common/core/shared_state").register = function(_plugin, api) status_api = api end
        ZenSpec.applyFeature("modules/library/status_bar")

        local region = { x = 35, y = 20, w = 10, h = 14 }
        status_api.repaintTitleBar({ dimen = { x = 0, y = 0, w = 600, h = 70 } }, { region })
        assert.are.same({ region }, painted)
        assert.are.same({ region }, dirty)
        assert.are.equal(1, #repaints)

        local row = {}
        local tb = {
            dimen = { x = 2, y = 3, w = 600, h = 70 },
            title_group = { { getSize = function() return { h = 4 } end } },
        }
        status_api.repaintTitleBar(tb, { region }, row)
        assert.are.same({ widget = row, x = 2, y = 7 }, repaints[2])
    end)

    it("refreshes only changed panel status items without rebuilding the menu", function()
        local status_api, tick
        local dirty, repaints, freed = {}, {}, {}
        ZenSpec.unload("ffi/blitbuffer")
        local Blitbuffer = require("ffi/blitbuffer")
        local framebuffer = Blitbuffer.new(600, 100, Blitbuffer.TYPE_BBRGB32)
        framebuffer:fill(Blitbuffer.ColorRGB32(247, 248, 249, 255))
        local expected = framebuffer:copy()
        require("ui/geometry").new = function(_self, values) return values end
        require("common/core/shared_state").register = function(_plugin, api) status_api = api end
        require("common/core/clock_timer").bind = function(_menu, callback) tick = callback end
        require("device").screen.bb = framebuffer
        UIManager.widgetRepaint = function() error("must not repaint the whole row") end
        UIManager.setDirty = function(_self, owner, mode, region)
            assert.is_nil(owner)
            assert.are.equal("ui", mode)
            dirty[#dirty + 1] = region
        end
        ZenSpec.applyFeature("modules/library/status_bar")

        local function row(time, width)
            return {
                dimen = { x = 0, y = 0, w = 580, h = 20 },
                getSize = function(self) return self.dimen end,
                paintTo = function(self, bb, x, y)
                    assert.are.same({ -6, 0 }, { x, y })
                    self.dimen.x, self.dimen.y = x, y
                    bb:paintRect(x + 6, y, width, 20, Blitbuffer.COLOR_BLACK)
                    bb:paintRect(x + 520, y, 54, 20, Blitbuffer.COLOR_BLACK)
                    repaints[#repaints + 1] = self
                end,
                free = function(self) freed[#freed + 1] = self end,
                _zen_status_item_values = { time = time, battery = "99" },
                _zen_status_item_regions = {
                    time = { x = 6, y = 0, w = width, h = 20 },
                    battery = { x = 520, y = 0, w = 54, h = 20 },
                },
            }
        end
        local previous, same, changed = row("12:34", 50), row("12:34", 50), row("1:00", 40)
        previous.dimen.x, previous.dimen.y = 10, 60
        local rows = { same, changed, row("1:01", 40) }
        local parent = { {}, previous, {}, resetLayout = function() end }
        local menu = {
            item_table = { panel = true },
            _zen_panel_refs = { status_row = {
                parent = parent, index = 2,
                build = function() return table.remove(rows, 1) end,
            } },
            updateItems = function() error("minute tick must not rebuild the panel") end,
        }
        UIManager._window_stack = { { widget = menu }, { widget = { toast = true } } }
        status_api.schedulePanelRefresh(menu)

        tick(menu)
        assert.are.equal(previous, parent[2])
        assert.are.same({ same }, freed)
        assert.is_true(Blitbuffer.tostring(expected) == Blitbuffer.tostring(framebuffer))
        assert.are.same({}, dirty)
        assert.are.same({}, repaints)

        menu.show_parent = { menu }
        UIManager._window_stack[1].widget = menu.show_parent
        tick(menu)
        assert.are.equal(changed, parent[2])
        assert.are.same({ same, previous }, freed)
        assert.are.same({ changed }, repaints)
        assert.are.same({ x = 10, y = 60, w = 580, h = 20 }, changed.dimen)
        assert.are.same({ { x = 16, y = 60, w = 50, h = 20 } }, dirty)
        expected:paintRect(16, 60, 50, 20, Blitbuffer.COLOR_WHITE)
        expected:paintRect(16, 60, 40, 20, Blitbuffer.COLOR_BLACK)
        assert.is_true(Blitbuffer.tostring(expected) == Blitbuffer.tostring(framebuffer))

        tick(menu)
        assert.are.same({ x = 16, y = 60, w = 40, h = 20 }, dirty[2])
        UIManager._window_stack[#UIManager._window_stack + 1] = { widget = {} }
        tick(menu)
        assert.are.equal(2, #dirty)
        menu.show_parent = nil
        UIManager._window_stack = {}
        tick(menu)
        assert.are.equal(2, #dirty)
        framebuffer:free()
        expected:free()
    end)

    it("keeps the patch active with empty status items", function()
        _G.ZEN_SPEC_PLUGIN.config.status_bar = {
            left_order = {}, center_order = {}, right_order = {},
        }

        ZenSpec.applyFeature("modules/library/status_bar")

        assert.is_true(_G.ZEN_SPEC_PLUGIN.config.features.status_bar)
        assert.are.same({}, _G.ZEN_SPEC_PLUGIN.config.status_bar.left_order)
        assert.are.same({}, _G.ZEN_SPEC_PLUGIN.config.status_bar.center_order)
        assert.are.same({}, _G.ZEN_SPEC_PLUGIN.config.status_bar.right_order)
        assert.is_function(FileManager._updateStatusBar)
        assert.is_function(_G.__ZENOS_BUILD_STATUS_ROW)
    end)

    it("unsubscribes its minute callback when FileManager closes", function()
        local unsubscribed
        require("common/core/clock_timer").unsubscribe = function(key) unsubscribed = key end
        ZenSpec.applyFeature("modules/library/status_bar")

        FileManager:onCloseWidget()

        assert.are.equal("filemanager_status_bar", unsubscribed)
    end)

    it("defaults Bluetooth before Wi-Fi and hides it when off or unsupported", function()
        local status_api
        require("common/core/shared_state").register = function(_plugin, api) status_api = api end
        local cached_state
        local state_reads = 0
        local Bluetooth = require("modules/interface/bluetooth/bluetooth")
        Bluetooth.getState = function()
            state_reads = state_reads + 1
            cached_state = true
            return cached_state
        end
        Bluetooth.getCachedState = function() return cached_state end
        require("common/ui/icons/inline_icon_map").bluetooth_on = "bluetooth-on"
        _G.ZEN_SPEC_PLUGIN.config.status_bar = { left_order = { "time" }, center_order = {} }
        stub_row_widgets()
        ZenSpec.applyFeature("modules/library/status_bar")
        assert.are.same({ "bluetooth", "wifi", "battery" }, _G.ZEN_SPEC_PLUGIN.config.status_bar.right_order)

        assert.are.equal("bluetooth-on", render_items(status_api, { "bluetooth" })[1].text)
        assert.are.equal("bluetooth-on", render_items(status_api, { "bluetooth" })[1].text)
        assert.are.equal(1, state_reads)
        cached_state = false
        assert.is_nil(render_items(status_api, { "bluetooth" }))
        cached_state = nil
        assert.is_nil(render_items(status_api, { "bluetooth" }))
        assert.are.equal(1, state_reads)
    end)

    it("only hides Wi-Fi when it is fully off", function()
        local status_api
        local SharedState = require("common/core/shared_state")
        SharedState.register = function(_plugin, api) status_api = api end
        _G.ZEN_SPEC_PLUGIN.config.status_bar.wifi_hide_when_off = true
        stub_row_widgets()
        ZenSpec.applyFeature("modules/library/status_bar")

        NetworkMgr.wifi_on = false
        assert.is_nil(render_items(status_api, { "wifi" }))

        _G.ZEN_SPEC_PLUGIN.config.status_bar.wifi_hide_when_off = false
        local off = render_items(status_api, { "wifi" })
        assert.are.equal("\u{ECA9}", off[1].text)

        _G.ZEN_SPEC_PLUGIN.config.status_bar.wifi_hide_when_off = true
        NetworkMgr.wifi_on = true
        NetworkMgr.connected = false
        NetworkMgr.pending_connection = true
        local connecting = render_items(status_api, { "wifi" })
        assert.are.equal("\u{ECA8}", connecting[1].text)
        assert.is_not_nil(connecting[1].fgcolor)

        NetworkMgr.connected = true
        NetworkMgr.pending_connection = false
        local connected = render_items(status_api, { "wifi" })
        assert.are.equal("\u{ECA8}", connected[1].text)
        assert.is_nil(connected[1].fgcolor)
    end)

    it("keeps Wi-Fi gray while changing or disconnected with the radio on", function()
        local status_api
        require("common/core/shared_state").register = function(_plugin, api) status_api = api end
        local Bluetooth = require("modules/interface/bluetooth/bluetooth")
        local changing = true
        Bluetooth.isChanging = function() return changing end
        NetworkMgr.isWifiChanging = function() return changing end
        require("common/ui/icons/inline_icon_map").bluetooth_on = "bluetooth-on"
        _G.ZEN_SPEC_PLUGIN.config.status_bar.wifi_hide_when_off = true
        stub_row_widgets()
        ZenSpec.applyFeature("modules/library/status_bar")
        for _i, wifi_on in ipairs({ false, true }) do
            NetworkMgr.wifi_on, NetworkMgr.connected = wifi_on, wifi_on
            assert.is_not_nil(render_items(status_api, { "wifi" })[1].fgcolor)
            assert.is_not_nil(render_items(status_api, { "bluetooth" })[1].fgcolor)
        end
        changing = false
        NetworkMgr.connected = false
        local failed = render_items(status_api, { "wifi" })
        assert.are.equal("\u{ECA8}", failed[1].text)
        assert.is_not_nil(failed[1].fgcolor)
        NetworkMgr.wifi_on = false
        assert.is_nil(render_items(status_api, { "wifi" }))
        assert.is_nil(render_items(status_api, { "bluetooth" }))
        assert.is_function(FileManager.onNetworkStateChanged)
    end)

    it("refreshes the settings Wi-Fi icon after reconnecting while a toast is visible", function()
        local status_api
        require("common/core/shared_state").register = function(_plugin, api) status_api = api end
        local changing = true
        NetworkMgr.isWifiChanging = function() return changing end
        stub_row_widgets()
        ZenSpec.applyFeature("modules/library/status_bar")
        local icon
        local refreshes = 0
        local settings = {
            _zen_status_refresh = function()
                icon = render_items(status_api, { "wifi" })[1]
                refreshes = refreshes + 1
            end,
        }
        FileManager.instance = FileManager
        UIManager._window_stack = {
            { widget = FileManager }, { widget = settings }, { widget = { toast = true } },
        }

        FileManager:onNetworkConnected()
        assert.is_not_nil(icon.fgcolor)
        changing = false
        FileManager:onNetworkStateChanged()
        assert.is_nil(icon.fgcolor)
        assert.are.equal(2, refreshes)
    end)

    it("does not repaint behind a Home page that hides its status bar", function()
        ZenSpec.applyFeature("modules/library/status_bar")
        UIManager._window_stack = {
            { widget = { _zen_home_show_status_bar = false } },
            { widget = { toast = true, invisible = true } },
        }

        local existing_row = {}
        local title_group = { {}, existing_row }
        FileManager.title_bar = { title_group = title_group }
        FileManager:_updateStatusBar()

        assert.are.equal(existing_row, title_group[2])
    end)

    it("builds hidden status rows without repainting them over the top widget", function()
        local repaint_count = 0
        UIManager.widgetRepaint = function() repaint_count = repaint_count + 1 end
        UIManager.setDirty = function() end
        _G.ZEN_SPEC_PLUGIN.config.status_bar = {
            left_order = {}, center_order = {}, right_order = {}, show_bottom_border = false,
        }
        status_paths(true)
        stub_row_widgets()
        ZenSpec.applyFeature("modules/library/status_bar")

        FileManager.title_bar = title_bar(1, { x = 0, y = 0, w = 600, h = 4 })
        local title_group = FileManager.title_bar.title_group
        local old_row = title_group[2]
        FileManager.instance = FileManager
        UIManager._window_stack = { { widget = FileManager } }

        FileManager.invisible = true
        FileManager:_updateStatusBar()
        assert.are_not.equal(old_row, title_group[2])
        assert.is_table(title_group[2]._zen_status_item_regions)
        assert.are.equal(0, repaint_count)

        FileManager.invisible = nil
        FileManager:_updateStatusBar()
        assert.are.equal(1, repaint_count)

        UIManager._window_stack[#UIManager._window_stack + 1] = { widget = {} }
        FileManager:_updateStatusBar()
        assert.are.equal(1, repaint_count)
    end)

    it("skips unchanged minute paints and repaints only changed title-row items", function()
        local date = "August 8th"
        require("common/core/date_format").format = function() return date end
        require("ui/widget/textwidget").new = function(_self, values)
            values.getSize = function() return { w = 30, h = 18 } end
            return values
        end
        local repaints, dirty = {}, {}
        UIManager.widgetRepaint = function(_self, widget, x, y)
            repaints[#repaints + 1] = { widget = widget, x = x, y = y }
        end
        UIManager.setDirty = function(_self, _widget, _mode, region) dirty[#dirty + 1] = region end
        _G.ZEN_SPEC_PLUGIN.config.status_bar = {
            left_order = { "date" }, center_order = {}, right_order = {}, show_bottom_border = false,
        }
        status_paths(true)
        stub_row_widgets()
        ZenSpec.applyFeature("modules/library/status_bar")

        FileManager.title_bar = title_bar(4, { x = 2, y = 3 })
        local title_group = FileManager.title_bar.title_group
        FileManager.instance = FileManager
        UIManager._window_stack = { { widget = FileManager } }
        FileManager:_updateStatusBar(true)

        FileManager:_updateStatusBar(false, true)
        assert.are.equal(0, #repaints)

        date = "August 9th"
        FileManager:_updateStatusBar(false, true)
        assert.are.same({ { widget = title_group[2], x = 2, y = 7 } }, repaints)
        assert.are.same({ { x = 2, y = 7, w = 30, h = 18 } }, dirty)
    end)

    it("builds the setup row without an extra titlebar repaint", function()
        local next_tick
        local repaint_count = 0
        _G.ZEN_SPEC_PLUGIN.config.status_bar = {
            left_order = {}, center_order = {}, right_order = {},
            show_bottom_border = false, hide_browser_bar = false,
        }
        FileManager.setupLayout = function() end
        FileManager.updateTitleBarPath = function(self, path) self.updated_path = path end
        UIManager.nextTick = function(_self, callback) next_tick = callback end
        UIManager.widgetRepaint = function() repaint_count = repaint_count + 1 end
        UIManager.setDirty = function() end
        require("common/core/clock_timer").subscribe = function() end
        require("common/core/clock_timer").unsubscribe = function() end
        status_paths(true)
        stub_row_widgets()
        ZenSpec.applyFeature("modules/library/status_bar")

        FileManager.title_bar = title_bar(1, { x = 0, y = 0, w = 600, h = 4 })
        local title_group = FileManager.title_bar.title_group
        local old_row = title_group[2]
        FileManager.file_chooser = { path = "/library" }
        FileManager.instance = FileManager
        UIManager._window_stack = { { widget = FileManager } }

        FileManager:setupLayout()
        assert.are_not.equal(old_row, title_group[2])
        assert.is_table(title_group[2]._zen_status_item_regions)
        assert.are.equal(0, repaint_count)

        next_tick()
        assert.are.equal("/library", FileManager.updated_path)
        assert.are.equal(0, repaint_count)

        FileManager:_updateStatusBar()
        assert.are.equal(1, repaint_count)
    end)

    it("updates minute subscriptions when the visible title items change", function()
        local subscribed, unsubscribed = 0, 0
        local timer = require("common/core/clock_timer")
        timer.subscribe = function() subscribed = subscribed + 1 end
        timer.unsubscribe = function() unsubscribed = unsubscribed + 1 end
        _G.ZEN_SPEC_PLUGIN.config.status_bar = {
            left_order = {}, center_order = { "date" }, right_order = {},
            show_bottom_border = false, hide_browser_bar = false,
        }
        FileManager.setupLayout = function() end
        UIManager.nextTick = function() end
        status_paths(true)
        stub_row_widgets()
        ZenSpec.applyFeature("modules/library/status_bar")
        local config = _G.ZEN_SPEC_PLUGIN.config.status_bar

        FileManager.title_bar = title_bar(1)
        FileManager.instance = FileManager

        FileManager:setupLayout()
        assert.are.equal(1, subscribed)

        config.center_order = {}
        FileManager:_updateStatusBar(true)
        assert.are.equal(1, unsubscribed)

        config.right_order = { "date" }
        FileManager:_updateStatusBar(true)
        assert.are.equal(2, subscribed)
    end)

    it("routes the real-folder chevron through onFolderUp", function()
        local status_api
        local back_callback
        ZenSpec.replace("common/core/paths", {
            getHomeDir = function() return "/library" end,
            normPath = function(path) return path end,
            isHomeLocked = function() return true end,
        })
        ZenSpec.replace("common/core/shared_state", {
            register = function(_plugin, api) status_api = api end,
            registerLoader = function() end,
        })
        ZenSpec.replace("ui/widget/button", {
            new = function(_, options)
                back_callback = options.callback
                error("back callback captured")
            end,
        })
        UIManager.scheduleIn = function(_, _, callback) callback() end

        ZenSpec.applyFeature("modules/library/status_bar")

        local folder_up_calls = 0
        local direct_change_calls = 0
        local file_manager = {
            file_chooser = {
                item_table = {},
                onFolderUp = function() folder_up_calls = folder_up_calls + 1 end,
                changeToPath = function() direct_change_calls = direct_change_calls + 1 end,
            },
        }
        local ok = pcall(status_api.createStatusRow, "/library/folder", file_manager)
        assert.is_false(ok)
        assert.is_function(back_callback)
        back_callback()

        assert.are.equal(1, folder_up_calls)
        assert.are.equal(0, direct_change_calls)
    end)

    it("clears restored item focus when the chevron navigates with underlines hidden", function()
        local status_api
        local back_callback
        _G.ZEN_SPEC_PLUGIN.config.features.browser_hide_underline = true
        ZenSpec.replace("common/core/paths", {
            getHomeDir = function() return "/library" end,
            normPath = function(path) return path end,
            isHomeLocked = function() return true end,
        })
        ZenSpec.replace("common/core/shared_state", {
            register = function(_plugin, api) status_api = api end,
            registerLoader = function() end,
        })
        ZenSpec.replace("ui/widget/button", {
            new = function(_, options)
                back_callback = options.callback
                error("back callback captured")
            end,
        })
        UIManager.scheduleIn = function(_, _, callback) callback() end

        ZenSpec.applyFeature("modules/library/status_bar")

        local unfocus_calls = 0
        local focused_item = {
            onUnfocus = function() unfocus_calls = unfocus_calls + 1 end,
        }
        local file_chooser = {
            item_table = {},
            itemnumber = 4,
            prev_itemnumber = 4,
            selected = { x = 1, y = 1 },
            layout = { { focused_item } },
            onFolderUp = function() end,
        }
        local ok = pcall(status_api.createStatusRow, "/library/folder", {
            file_chooser = file_chooser,
        })
        assert.is_false(ok)
        back_callback()

        assert.are.equal(1, unfocus_calls)
        assert.is_nil(file_chooser.itemnumber)
        assert.is_nil(file_chooser.prev_itemnumber)
    end)

    it("hides back at the Folder tab root and shows it in descendants", function()
        local status_api
        local back_buttons = 0
        _G.ZEN_SPEC_PLUGIN.config.features.navbar = true
        _G.ZEN_SPEC_PLUGIN.config.navbar = {
            show_tabs = { folder = true },
            folder_path = "/library/Fiction/",
        }
        require("ui/widget/textwidget").new = function(_self, values)
            values.getSize = function() return { w = 40, h = 18 } end
            values.free = function() end
            return values
        end
        _G.ZEN_SPEC_PLUGIN.config.status_bar = {
            left_order = {}, center_order = {}, right_order = {}, show_bottom_border = false,
        }
        stub_row_widgets()
        ZenSpec.replace("common/core/paths", {
            getHomeDir = function() return "/library" end,
            normPath = function(path) return path end,
            isHomeLocked = function() return false end,
        })
        ZenSpec.replace("common/core/shared_state", {
            register = function(_plugin, api) status_api = api end,
            registerLoader = function() end,
        })
        ZenSpec.replace("ui/widget/button", {
            new = function()
                back_buttons = back_buttons + 1
                return {
                    label_widget = { free = function() end }, frame = {},
                    getSize = function() return { w = 28, h = 28 } end,
                }
            end,
        })

        ZenSpec.applyFeature("modules/library/status_bar")

        local file_manager = { file_chooser = { item_table = {} } }
        status_api.createStatusRow("/library/Fiction", file_manager)
        assert.are.equal(0, back_buttons)
        assert.is_nil(file_manager._zen_back_tap_zone)

        status_api.createStatusRow("/library/Fiction/Series", file_manager)
        assert.are.equal(1, back_buttons)
        assert.is_table(file_manager._zen_back_tap_zone)
    end)

    it("shows the battery percentage unless hidden", function()
        require("device").getPowerDevice = function()
            return { getCapacity = function() return 73 end }
        end
        require("common/ui/battery_icon").new = function(_self, values) return values end
        local status_api
        require("common/core/shared_state").register = function(_plugin, api) status_api = api end
        stub_row_widgets()
        ZenSpec.applyFeature("modules/library/status_bar")

        local row = render_row(status_api, { "battery" })
        local widgets = row[1][1][2]
        assert.are.equal(2, #widgets)
        assert.is_true(widgets[1].label_after)
        assert.are.equal("73%", widgets[2].text)
        assert.are.same({ "B", "73%", "", "0" }, fields(row._zen_status_item_values.battery))

        _G.ZEN_SPEC_PLUGIN.config.status_bar.battery_hide_percent = true
        row = render_row(status_api, { "battery" })
        widgets = row[1][1][2]
        assert.are.equal(1, #widgets)
        assert.is_false(widgets[1].label_after)
        assert.are.same({ "B", "", "", "0" }, fields(row._zen_status_item_values.battery))
    end)

    it("hides back only for a directly opened Archive root", function()
        local status_api
        local back_buttons = 0
        _G.ZEN_SPEC_PLUGIN.config.status_bar = {
            left_order = {}, center_order = {}, right_order = {}, show_bottom_border = false,
        }
        stub_row_widgets()
        ZenSpec.replace("common/core/paths", {
            getHomeDir = function() return "/library" end,
            normPath = function(path) return path end,
            isHomeLocked = function() return false end,
        })
        ZenSpec.replace("common/core/shared_state", {
            register = function(_plugin, api) status_api = api end,
            registerLoader = function() end,
        })
        ZenSpec.replace("ui/widget/button", {
            new = function()
                back_buttons = back_buttons + 1
                return {
                    label_widget = { free = function() end }, frame = {},
                    getSize = function() return { w = 28, h = 28 } end,
                }
            end,
        })

        ZenSpec.applyFeature("modules/library/status_bar")

        local file_manager = {
            file_chooser = {
                item_table = {},
                _zen_direct_archive_root = "/archive",
            },
        }
        status_api.createStatusRow("/archive", file_manager)
        assert.are.equal(0, back_buttons)
        assert.is_nil(file_manager._zen_back_tap_zone)

        file_manager.file_chooser._zen_direct_archive_root = nil
        status_api.createStatusRow("/archive", file_manager)
        assert.are.equal(1, back_buttons)
        assert.is_table(file_manager._zen_back_tap_zone)
    end)
end)
