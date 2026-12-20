-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- A reading default set by the user is stamped here; each book drops its older saved value on open.
---@class ZenReaderDefaultSync
local M = {}

local STATE = "zen_reader_default_stamps" -- { seq = n, keys = { [default key] = seq when set } }
local BOOK_SEQ = "zen_reader_defaults_seq" -- sidecar: seq the book has caught up with
-- Sidecar keys cleared along with the default's own key.
local BOOK_EXTRA = {
    cre_font = "font_face",
    cre_font_family_fonts = "font_family_fonts",
    copt_h_page_margins = "zen_sync_h_page_margins",
}
-- Style sheet defaults share the prefix but stay per book.
local UNTRACKED = { copt_css = true, copt_fb2_css = true }
local paused = false

---@param key any
---@return boolean
function M.tracks(key)
    if type(key) ~= "string" then return false end
    return BOOK_EXTRA[key] ~= nil or not UNTRACKED[key] and key:find("^[ck]opt_") ~= nil
end

-- The open book follows the default now, so what is changed in it later stays its own.
local function sync_open_book(key, value, seq)
    local ReaderUI = package.loaded["apps/reader/readerui"]
    local reader = ReaderUI and ReaderUI.instance
    if not (reader and reader.document and reader.doc_settings) then return end
    reader.doc_settings:saveSetting(BOOK_SEQ, seq)
    local Settings = require("common/reader/config_options")
    local util = require("util")
    local name, current
    if key == "cre_font" then
        name, current = "font_face", reader.font and reader.font.font_face
    elseif key:sub(1, 4) == Settings.group(reader) and reader.document.configurable then
        name = key:sub(6)
        current = reader.document.configurable[name]
    end
    if value ~= nil and current ~= nil and not util.tableEquals(current, value) then
        Settings.apply(reader, name, util.tableDeepCopy(value))
    end
end

function M.install()
    -- KOReader's only per-book hook that runs before any reader module reads the sidecar
    -- (DocSettingsLoad is consumed by its DocSettingTweak plugin).
    local SettingsMigration = require("ui/data/settings_migration")
    if not SettingsMigration._zen_default_sync then
        SettingsMigration._zen_default_sync = true
        local migrate = SettingsMigration.migrateSettings
        SettingsMigration.migrateSettings = function(self, config)
            migrate(self, config)
            if config ~= G_reader_settings then pcall(M.syncBook, config) end
        end
    end
    local settings = G_reader_settings
    if rawget(settings, "_zen_default_sync") then return end
    settings._zen_default_sync = true
    local save = settings.saveSetting
    settings.saveSetting = function(self, key, value)
        local result = save(self, key, value)
        if paused or not M.tracks(key) then return result end
        local state = self:readSetting(STATE) or { seq = 0, keys = {} }
        state.seq = state.seq + 1
        state.keys[key] = state.seq
        save(self, STATE, state)
        local ok, err = pcall(sync_open_book, key, value, state.seq)
        if not ok then
            require("common/core/zen_logger").new("common/reader/default_sync").warn("Open book not updated:", key, err)
        end
        return result
    end
end

-- For presets and forced values, which must leave saved book settings alone.
---@param fn function
---@param ... any
---@return any
function M.quietly(fn, ...)
    local was_paused = paused
    paused = true
    local ok, result = pcall(fn, ...)
    paused = was_paused
    if not ok then error(result, 0) end
    return result
end

---@param doc_settings table
function M.syncBook(doc_settings)
    local state = G_reader_settings:readSetting(STATE)
    local seen = doc_settings:readSetting(BOOK_SEQ) or 0
    if type(state) ~= "table" or seen >= state.seq then return end
    for key, seq in pairs(state.keys) do
        if seq > seen then
            doc_settings:delSetting(key)
            if BOOK_EXTRA[key] then doc_settings:delSetting(BOOK_EXTRA[key]) end
        end
    end
    doc_settings:saveSetting(BOOK_SEQ, state.seq)
end

return M
