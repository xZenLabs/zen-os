-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- TBR index part: the one-time move of legacy "abandoned" statuses into the TBR collection.
---@param ctx table
---@return fun()
return function(ctx)
    local BookStatus = require("common/books/book_status")
    local ConfigManager = require("config/manager")
    local DocSettings = require("docsettings")
    local ReadCollection = require("readcollection")
    local logger, clear_results, migration_needed = ctx.logger, ctx.clear_results, ctx.migration_needed
    local ensure_inventory, ensure_collection, collection_name = ctx.ensure_inventory, ctx.ensure_collection,
        ctx.collection_name
    local sidecar_signature, get_status_row, status_transaction = ctx.sidecar_signature, ctx.get_status_row,
        ctx.status_transaction
    local write_status_row, delete_status_row = ctx.write_status_row, ctx.delete_status_row

    local function migrate_legacy_tbr()
        if not migration_needed() then return end
        local inventory_result = { ensure_inventory() }
        local books = inventory_result[1]
        local complete = inventory_result[3]
        if not complete then return end
        if not ensure_collection() then return end
        local coll_name = collection_name()

        local migrated = 0
        local collection_changed = false
        local filemanagerutil = require("apps/filemanager/filemanagerutil")
        local BookList = require("ui/widget/booklist")
        status_transaction(function()
            for _i, book in ipairs(books) do
                local signature = sidecar_signature(book.path, book.attr)
                if signature then
                    local cached = get_status_row(book.path)
                    if not cached or cached.signature ~= signature or cached.status == "abandoned" then
                        local ok_doc, doc = pcall(DocSettings.open, DocSettings, book.path)
                        if ok_doc and doc then
                            local summary = doc:readSetting("summary") or {}
                            local status = BookStatus.migrateLegacyMarker(
                                book.path, summary.status, doc)
                            if status == "abandoned" then
                                if not ReadCollection:isFileInCollection(book.path, coll_name) then
                                    ReadCollection:addItem(book.path, coll_name, book.attr)
                                    collection_changed = true
                                end
                                summary.status = nil
                                filemanagerutil.saveSummary(doc, summary)
                                BookList.setBookInfoCacheProperty(book.path, "status", nil)
                                delete_status_row(book.path)
                                migrated = migrated + 1
                            else
                                local percent_finished = doc:readSetting("percent_finished")
                                write_status_row(book.path, signature, status, percent_finished,
                                    BookStatus.getComputedStatus(
                                        book.path, status, percent_finished, doc))
                            end
                        end
                    end
                end
            end
        end)
        if collection_changed then ReadCollection:write({ [coll_name] = true }) end

        local config = ConfigManager.get()
        if type(config) == "table" then
            config._meta = type(config._meta) == "table" and config._meta or {}
            config._meta.tbr_collection_migrated = true
            ConfigManager.save(config)
        end
        ctx.collection_signature = nil
        clear_results(migrated > 0)
        logger.info("legacy TBR statuses migrated", migrated)
    end

    return migrate_legacy_tbr
end
