describe("incognito mode guards", function()
    local original_plugin
    local original_reader_ui

    before_each(function()
        original_plugin = rawget(_G, "__ZEN_UI_PLUGIN")
        original_reader_ui = package.loaded["apps/reader/readerui"]
        ZenSpec.unload("modules/global/patches/incognito_mode")
        -- Preloaded so apply patches it now, leaving no on_require hook behind.
        ZenSpec.replace("apps/reader/readerui", { showFileManager = function() end })
    end)

    after_each(function()
        _G.__ZEN_UI_PLUGIN = original_plugin
        package.loaded["apps/reader/readerui"] = original_reader_ui
    end)

    -- Fakes the scheduler and the dispatch action a timeout ends through.
    local function stub_timeout(plugin)
        local env = { schedules = 0, ticks = {}, unscheduled = 0, saves = 0 }
        ZenSpec.replace("readhistory", { addItem = function() end })
        ZenSpec.replace("docsettings", { flush = function() end })
        ZenSpec.replace("pluginloader", {
            loadPlugins = function() return {} end,
            getPluginInstance = function() return nil end,
        })
        ZenSpec.replace("ui/uimanager", {
            scheduleIn = function(_self, delay, callback)
                env.schedules = env.schedules + 1
                env.delay, env.callback = delay, callback
            end,
            nextTick = function(_self, callback) env.ticks[#env.ticks + 1] = callback end,
            unschedule = function() env.unscheduled = env.unscheduled + 1 end,
        })
        ZenSpec.replace("common/dispatch_action", {
            setIncognitoMode = function(_plugin, enabled, opts)
                env.expired = { enabled = enabled, timed_out = opts and opts.timed_out }
            end,
        })
        plugin.saveConfig = function() env.saves = env.saves + 1 end
        _G.__ZEN_UI_PLUGIN = plugin
        return env
    end

    it("suppresses history and sidecar writes only while enabled", function()
        local history_calls = 0
        local flush_calls = 0
        local stats_calls = {
            annotations = 0,
            init = 0,
            insert = 0,
            metadata = 0,
            page = 0,
        }
        local ReadHistory = { addItem = function() history_calls = history_calls + 1; return "history" end }
        local DocSettings = { flush = function() flush_calls = flush_calls + 1; return "flush" end }
        local Statistics = {
            name = "statistics",
            initData = function() stats_calls.init = stats_calls.init + 1; return "init" end,
            getIdBookDB = function() return 42 end,
            onPageUpdate = function() stats_calls.page = stats_calls.page + 1; return "page" end,
            insertDB = function() stats_calls.insert = stats_calls.insert + 1; return "insert" end,
            onAnnotationsModified = function() stats_calls.annotations = stats_calls.annotations + 1 end,
            onBookMetadataChanged = function() stats_calls.metadata = stats_calls.metadata + 1 end,
            resetVolatileStats = function(self, now_ts)
                self.page_stat = now_ts and { [self.curr_page] = { { now_ts, 0 } } } or {}
            end,
        }
        local stats_instance = setmetatable({
            curr_page = 1,
            isEnabledAndNotFrozen = function() return true end,
            ui = { getCurrentPage = function() return 9 end },
        }, { __index = Statistics })
        ZenSpec.replace("readhistory", ReadHistory)
        ZenSpec.replace("docsettings", DocSettings)
        ZenSpec.replace("pluginloader", {
            loadPlugins = function() return { Statistics } end,
            getPluginInstance = function() return stats_instance end,
        })
        local plugin = { config = { features = { incognito_mode = false } } }
        _G.__ZEN_UI_PLUGIN = plugin

        local Incognito = require("modules/global/patches/incognito_mode")
        ZenSpec.applyFeature("modules/global/patches/incognito_mode")
        assert.are.equal("history", ReadHistory:addItem("book"))
        assert.are.equal("flush", DocSettings:flush())
        assert.are.equal("init", stats_instance:initData())
        assert.are.equal(42, stats_instance:getIdBookDB())
        assert.are.equal("page", stats_instance:onPageUpdate(2))
        assert.are.equal("insert", stats_instance:insertDB())
        stats_instance:onAnnotationsModified({})
        stats_instance:onBookMetadataChanged({})

        Incognito.beforeEnable()
        plugin.config.features.incognito_mode = true
        assert.is_nil(ReadHistory:addItem("book"))
        assert.is_nil(DocSettings:flush())
        assert.is_nil(stats_instance:initData())
        assert.is_nil(stats_instance:getIdBookDB())
        assert.is_nil(stats_instance:onPageUpdate(3))
        assert.is_nil(stats_instance:insertDB())
        stats_instance:onAnnotationsModified({})
        stats_instance:onBookMetadataChanged({})
        assert.are.equal(1, history_calls)
        assert.are.equal(1, flush_calls)
        assert.are.same({
            annotations = 1,
            init = 1,
            insert = 2,
            metadata = 1,
            page = 2,
        }, stats_calls)
        assert.are.same({}, stats_instance.page_stat)

        plugin.config.features.incognito_mode = false
        Incognito.afterDisable()
        assert.are.equal(2, stats_calls.init)
        assert.is_nil(stats_instance._zen_incognito_needs_init)
        assert.are.equal(9, stats_instance.curr_page)
        assert.is_not_nil(stats_instance.page_stat[9])
    end)

    it("persists and resumes the configured timeout", function()
        local plugin = {
            config = {
                features = { incognito_mode = false },
                incognito = { timeout_minutes = 5 },
            },
        }
        local env = stub_timeout(plugin)

        local Incognito = require("modules/global/patches/incognito_mode")
        ZenSpec.applyFeature("modules/global/patches/incognito_mode")
        plugin.config.features.incognito_mode = true
        Incognito.afterEnable(plugin)
        assert.are.equal(300, env.delay)
        assert.is_not_nil(plugin.config.incognito.timeout_at)

        Incognito.onSuspend()
        assert.are.equal(1, env.unscheduled)
        Incognito.onResume(plugin)
        assert.is_true(env.delay > 0 and env.delay <= 300)

        assert.is_true(Incognito.setTimeoutMinutes(plugin, 15))
        assert.are.equal(15, plugin.config.incognito.timeout_minutes)
        assert.are.equal(900, env.delay)
        assert.are.equal(1, env.saves)

        plugin.config.incognito.timeout_at = os.time() - 1
        env.callback()
        assert.are.same({ enabled = false, timed_out = true }, env.expired)
    end)

    it("holds a timeout that lapses in a book until the library is shown", function()
        local ReaderUI = package.loaded["apps/reader/readerui"]
        local library_shown = 0
        ReaderUI.showFileManager = function() library_shown = library_shown + 1 end
        ReaderUI.instance = {}
        local plugin = {
            config = {
                features = { incognito_mode = true },
                incognito = { timeout_minutes = 5, timeout_at = os.time() + 60 },
            },
        }
        local env = stub_timeout(plugin)

        local Incognito = require("modules/global/patches/incognito_mode")
        ZenSpec.applyFeature("modules/global/patches/incognito_mode")
        assert.are.equal(1, env.schedules)

        plugin.config.incognito.timeout_at = os.time() - 1
        env.callback()
        Incognito.onSuspend()
        Incognito.onResume(plugin)
        assert.is_nil(env.expired)
        assert.are.equal(1, env.schedules) -- no polling while the book stays open
        assert.is_not_nil(plugin.config.incognito.timeout_at)

        ReaderUI.instance = nil
        ReaderUI:showFileManager()
        assert.are.equal(1, library_shown)
        assert.is_nil(env.expired)
        assert.are.equal(1, #env.ticks)
        env.ticks[1]()
        assert.are.same({ enabled = false, timed_out = true }, env.expired)
    end)

    it("holds a lapsed timeout on a cold start into a book", function()
        local plugin = {
            config = {
                features = { incognito_mode = true },
                incognito = { timeout_minutes = 5, timeout_at = os.time() - 1 },
            },
            ui = { document = {} },
        }
        local env = stub_timeout(plugin)

        ZenSpec.applyFeature("modules/global/patches/incognito_mode")
        assert.is_nil(env.expired)
        assert.are.equal(0, env.schedules)
    end)
end)

describe("lockdown mode guards", function()
    local original_plugin

    before_each(function()
        original_plugin = rawget(_G, "__ZEN_UI_PLUGIN")
        ZenSpec.unload("modules/global/patches/lockdown_mode")
    end)

    after_each(function()
        _G.__ZEN_UI_PLUGIN = original_plugin
    end)

    it("blocks configured hold gestures only while lockdown is active", function()
        local hold_calls = 0
        local pan_calls = 0
        local ReaderHighlight = {
            onHold = function() hold_calls = hold_calls + 1; return "hold" end,
            onHoldPan = function() pan_calls = pan_calls + 1; return "pan" end,
        }
        ZenSpec.replace("apps/reader/modules/readerhighlight", ReaderHighlight)
        local plugin = {
            config = {
                features = { lockdown_mode = false },
                lockdown = { disable_hold_search = true, disable_word_selection = true },
            },
        }
        _G.__ZEN_UI_PLUGIN = plugin

        ZenSpec.applyFeature("modules/global/patches/lockdown_mode")
        assert.are.equal("hold", ReaderHighlight:onHold({}, {}))
        assert.are.equal("pan", ReaderHighlight:onHoldPan({}, {}))

        plugin.config.features.lockdown_mode = true
        assert.is_false(ReaderHighlight:onHold({}, {}))
        assert.is_false(ReaderHighlight:onHoldPan({}, {}))
        assert.are.equal(1, hold_calls)
        assert.are.equal(1, pan_calls)
    end)

    it("saves and restores the pre-magnification browser layout", function()
        local values = {
            nb_cols_portrait = 4,
            nb_rows_portrait = 5,
            files_per_page = 12,
        }
        local BookInfoManager = {
            getSetting = function(_self, key) return values[key] end,
            saveSetting = function(_self, key, value) values[key] = value end,
        }
        ZenSpec.replace("bookinfomanager", BookInfoManager)
        local lockdown = { magnify_ui = true }
        local plugin = { config = { lockdown = lockdown } }
        local Lockdown = require("modules/global/patches/lockdown_mode")

        Lockdown.apply_magnify_layout(plugin, true)
        assert.are.same({ 2, 2, 3 }, {
            values.nb_cols_portrait, values.nb_rows_portrait, values.files_per_page,
        })

        Lockdown.apply_magnify_layout(plugin, false)
        assert.are.same({ 4, 5, 12 }, {
            values.nb_cols_portrait, values.nb_rows_portrait, values.files_per_page,
        })
        assert.is_nil(lockdown._pre_nb_cols_portrait)
        assert.is_nil(lockdown._pre_nb_rows_portrait)
        assert.is_nil(lockdown._pre_files_per_page)
    end)
end)
