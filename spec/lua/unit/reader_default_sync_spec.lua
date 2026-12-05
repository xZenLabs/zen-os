describe("reader default sync", function()
    local DefaultSync, globals, previous_settings, previous_reader_ui, ReaderUI
    local previous_migration, SettingsMigration, migrated

    local function open_reader(doc)
        local events = {}
        local reader = {
            rolling = {}, doc_settings = doc, font = { font_face = "Old" },
            document = { configurable = { font_size = 26, line_spacing = 120 } },
            config = { options = { prefix = "copt", { options = {
                { name = "font_size", values = { 12, 24, 36 }, event = "SetFontSize" },
                { name = "line_spacing", values = { 100, 120 }, event = "SetLineSpace" },
            } } } },
        }
        reader.handleEvent = function(_self, event)
            events[#events + 1] = event.handler
            if event.handler == "onConfigChange" then reader.document.configurable[event.args[1]] = event.args[2] end
            if event.handler == "onSetFont" then reader.font.font_face = event.args[1] end
        end
        ReaderUI.instance = reader
        return reader, events
    end

    before_each(function()
        ZenSpec.unload("common/reader_default_sync")
        DefaultSync = require("common/reader_default_sync")
        previous_settings, globals = _G.G_reader_settings, ZenSpec.memorySettings({ unrelated = 42 })
        _G.G_reader_settings = globals
        previous_reader_ui, ReaderUI = package.loaded["apps/reader/readerui"], {}
        package.loaded["apps/reader/readerui"] = ReaderUI
        migrated = {}
        previous_migration = package.loaded["ui/data/settings_migration"]
        SettingsMigration = { migrateSettings = function(_self, config) migrated[#migrated + 1] = config end }
        package.loaded["ui/data/settings_migration"] = SettingsMigration
        DefaultSync.install()
    end)

    after_each(function()
        _G.G_reader_settings = previous_settings
        package.loaded["apps/reader/readerui"] = previous_reader_ui
        package.loaded["ui/data/settings_migration"] = previous_migration
    end)

    it("catches a book up when KOReader migrates its settings on open, but never the global settings", function()
        local doc = ZenSpec.memorySettings({ copt_font_size = 26 })
        globals:saveSetting("copt_font_size", 22)
        SettingsMigration:migrateSettings(globals)
        assert.are.equal(22, globals.data.copt_font_size)
        SettingsMigration:migrateSettings(doc)
        assert.are.same({ globals, doc }, migrated)
        assert.are.same({ zen_reader_defaults_seq = 1 }, doc.data)
    end)

    it("replaces a book's saved values with defaults set since it last opened", function()
        local doc = ZenSpec.memorySettings({ copt_font_size = 26, copt_line_spacing = 120, font_face = "Old",
            font_family_fonts = { serif = "Old" }, copt_h_page_margins = { 20, 40 },
            zen_sync_h_page_margins = false, percent_finished = 0.5 })
        globals:saveSetting("copt_font_size", 22)
        globals:saveSetting("cre_font", "New")
        globals:saveSetting("cre_font_family_fonts", { serif = "New" })
        globals:saveSetting("copt_h_page_margins", { 30, 30 })
        DefaultSync.syncBook(doc)
        assert.are.same({ copt_line_spacing = 120, percent_finished = 0.5, zen_reader_defaults_seq = 4 }, doc.data)
    end)

    it("keeps what a book changes after catching up, until that default is set again", function()
        local doc = ZenSpec.memorySettings({ copt_font_size = 26 })
        globals:saveSetting("copt_font_size", 22)
        DefaultSync.syncBook(doc)
        doc:saveSetting("copt_font_size", 28)
        globals:saveSetting("copt_line_spacing", 110)
        DefaultSync.syncBook(doc)
        assert.are.equal(28, doc.data.copt_font_size)
        -- Same value, set again: still the user asking for it everywhere.
        globals:saveSetting("copt_font_size", 22)
        DefaultSync.syncBook(doc)
        assert.is_nil(doc.data.copt_font_size)
    end)

    it("leaves books alone until a tracked default is set", function()
        local doc = ZenSpec.memorySettings({ copt_font_size = 26, css = "book.css" })
        globals:saveSetting("unrelated", 43)
        globals:saveSetting("copt_css", "default.css")
        globals:saveSetting("copt_fb2_css", "fb2.css")
        globals:saveSetting("hyphenation", true)
        DefaultSync.syncBook(doc)
        assert.are.same({ copt_font_size = 26, css = "book.css" }, doc.data)
        assert.is_nil(globals.data.zen_reader_default_stamps)
        assert.is_true(DefaultSync.tracks("copt_embedded_css"))
        assert.is_true(DefaultSync.tracks("kopt_contrast"))
    end)

    it("does not stamp presets saved quietly", function()
        local doc = ZenSpec.memorySettings({ copt_font_size = 26 })
        DefaultSync.quietly(globals.saveSetting, globals, "copt_font_size", 23)
        assert.has_error(function() DefaultSync.quietly(error, "preset failed") end, "preset failed")
        DefaultSync.syncBook(doc)
        assert.are.equal(23, globals.data.copt_font_size)
        assert.are.equal(26, doc.data.copt_font_size)
        globals:saveSetting("copt_font_size", 22)
        DefaultSync.syncBook(doc)
        assert.is_nil(doc.data.copt_font_size)
    end)

    it("applies a different default to the open book at once and keeps its later changes", function()
        local doc = ZenSpec.memorySettings({})
        local reader, events = open_reader(doc)
        globals:saveSetting("copt_font_size", 22)
        globals:saveSetting("cre_font", "New")
        assert.are.same({ "onConfigChange", "onSetFontSize", "onSetFont" }, events)
        assert.are.equal(22, reader.document.configurable.font_size)
        doc:saveSetting("copt_font_size", 28)
        DefaultSync.syncBook(doc)
        assert.are.equal(28, doc.data.copt_font_size)
    end)

    it("does not rerender the open book for its own value or another document type", function()
        local _reader, events = open_reader(ZenSpec.memorySettings({}))
        globals:saveSetting("copt_font_size", 26)
        globals:saveSetting("cre_font", "Old")
        globals:saveSetting("cre_font_family_fonts", { serif = "New" })
        globals:saveSetting("kopt_font_size", 1.2)
        assert.are.same({}, events)
    end)

    it("installs once", function()
        DefaultSync.install()
        globals:saveSetting("copt_font_size", 22)
        assert.are.equal(1, globals.data.zen_reader_default_stamps.seq)
        local synced = 0
        DefaultSync.syncBook = function() synced = synced + 1 end
        SettingsMigration:migrateSettings(ZenSpec.memorySettings({}))
        assert.are.equal(1, synced)
    end)
end)
