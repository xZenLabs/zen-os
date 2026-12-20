-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Item table cache part: the on-disk listing snapshot, written on flush events.
---@param ctx table
return function(ctx)
    local plugin, FileChooser, logger, now = ctx.plugin, ctx.FileChooser, ctx.logger, ctx.now
    local status_filter_active, validate_children = ctx.status_filter_active, ctx.validate_children
    local directory_signature, build_tree_signature = ctx.directory_signature, ctx.build_tree_signature
    local tree_signature_matches = ctx.tree_signature_matches
    local PERSISTED_CACHE_MAX = 4
    local PERSISTED_ITEM_MAX = 4096
    local PERSISTED_SCHEMA = 6
    -- Disk snapshot, loaded on demand and released after each flush event.
    local persisted_cache
    local persisted_store
    local persisted_keys -- path -> key on disk while released
    -- Writes are batched until FlushSettings/SaveSettings (suspend, FM close) to spare flash.
    local pending = { values = {}, order = {} } -- false value = drop
    local persist_owner = {}
    FileChooser._zen_item_table_cache_persist_owner = persist_owner

    local function compatibility_key()
        local plugin_version = plugin and plugin.version
        if type(plugin_version) ~= "string" or plugin_version == "" then
            local ok_meta, meta = pcall(require, "_meta")
            plugin_version = ok_meta and type(meta) == "table" and meta.version or "dev"
        end

        local koreader_version = rawget(_G, "KOREADER_VERSION")
            or rawget(_G, "KO_VERSION") or rawget(_G, "GIT_REV")
        if koreader_version == nil then
            local ok_version, version = pcall(require, "version")
            if ok_version and type(version) == "table" then
                koreader_version = version.version or version.short or version.git
                    or version.git_rev or version.build or version.tag
            elseif ok_version and type(version) == "string" then
                koreader_version = version
            end
        end
        return table.concat({
            tostring(PERSISTED_SCHEMA), tostring(plugin_version),
            tostring(koreader_version or "unknown"),
        }, "|")
    end

    local function empty_persisted_cache()
        return {
            schema = PERSISTED_SCHEMA,
            compatibility = compatibility_key(),
            values = {},
            order = {},
        }
    end

    local function load_persisted_cache()
        if persisted_cache then return persisted_cache end
        local started_at = now()
        local ok_luasettings, LuaSettings = pcall(require, "luasettings")
        if not (ok_luasettings and LuaSettings and type(LuaSettings.open) == "function") then
            persisted_cache = empty_persisted_cache()
            logger.measure("Library snapshot loaded", (now() - started_at) * 1000,
                "cache=unavailable", "entries=", 0)
            return persisted_cache
        end

        local ok_root, root_dir = pcall(require("config/preset_store").rootDir)
        local ok_open, store
        if ok_root and type(root_dir) == "string" and root_dir ~= "" then
            ok_open, store = pcall(LuaSettings.open, LuaSettings,
                root_dir .. "/library_item_cache.lua")
        end
        if not ok_open or type(store) ~= "table" then
            persisted_cache = empty_persisted_cache()
            logger.measure("Library snapshot loaded", (now() - started_at) * 1000,
                "cache=open_failed", "entries=", 0)
            return persisted_cache
        end
        persisted_store = store
        local data = store.data
        local compatible = type(data) == "table"
            and data.schema == PERSISTED_SCHEMA
            and data.compatibility == compatibility_key()
            and type(data.values) == "table"
            and type(data.order) == "table"
        persisted_cache = compatible and data or empty_persisted_cache()
        logger.measure("Library snapshot loaded", (now() - started_at) * 1000,
            compatible and "cache=hit" or "cache=incompatible",
            "entries=", #persisted_cache.order)
        return persisted_cache
    end

    local function release_persisted_cache()
        if not persisted_cache then return end
        persisted_keys = {}
        for path, value in pairs(persisted_cache.values) do persisted_keys[path] = value.key end
        persisted_cache, persisted_store = nil, nil
    end

    local function remove_path(order, path)
        for index = #order, 1, -1 do
            if order[index] == path then table.remove(order, index) end
        end
    end

    local function set_pending(path, entry)
        if pending.values[path] == nil then pending.order[#pending.order + 1] = path end
        pending.values[path] = entry
        local count = 0
        for index = #pending.order, 1, -1 do
            local queued = pending.order[index]
            if pending.values[queued] then
                count = count + 1
                if count > PERSISTED_CACHE_MAX then
                    pending.values[queued] = nil
                    table.remove(pending.order, index)
                end
            end
        end
    end

    local function flush_persisted_cache()
        if FileChooser._zen_item_table_cache_persist_owner ~= persist_owner then return end
        if not pending.clear and #pending.order == 0 then
            release_persisted_cache()
            return
        end
        local cache = load_persisted_cache()
        if pending.clear then cache.values, cache.order = {}, {} end
        for _i, path in ipairs(pending.order) do
            local entry = pending.values[path]
            if entry then
                if not cache.values[path] then cache.order[#cache.order + 1] = path end
                cache.values[path] = entry
            elseif cache.values[path] then
                cache.values[path] = nil
                remove_path(cache.order, path)
            end
        end
        pending = { values = {}, order = {} }
        while #cache.order > PERSISTED_CACHE_MAX do
            cache.values[table.remove(cache.order, 1)] = nil
        end
        if not (persisted_store and type(persisted_store.flush) == "function") then
            release_persisted_cache()
            return
        end
        local started_at = now()
        local invalid_paths = {}
        local signature_fallbacks = 0
        for _i, path in ipairs(cache.order) do
            local value = cache.values[path]
            -- Writes are deferred: reject listings whose root changed since the scan.
            if value and value.needs_tree_signature
                    and value.key ~= tostring(value.stable_key) .. "|" .. directory_signature(path) then
                logger.warn("Library snapshot rejected", "path=", path, "reason=", "root_changed")
                invalid_paths[#invalid_paths + 1] = path
            elseif value and value.needs_tree_signature then
                local ok_signature, signature, signature_mode, signature_reason =
                    pcall(build_tree_signature, path, value.requires_full_tree)
                if not ok_signature then
                    signature_reason = tostring(signature)
                    signature = nil
                    signature_mode = "failed"
                end
                if signature_mode == "root" and value.requires_full_tree then
                    signature = nil
                    signature_reason = "flat_view_requires_full_tree"
                end
                if signature then
                    value.tree_signature = signature
                    value.tree_signature_mode = signature_mode
                    value.needs_tree_signature = nil
                    if signature_mode ~= "full" and value.requires_full_tree then
                        signature_fallbacks = signature_fallbacks + 1
                        logger.warn("Library snapshot signature degraded",
                            "path=", path, "mode=", tostring(signature_mode),
                            "reason=", tostring(signature_reason))
                    end
                else
                    logger.warn("Library snapshot signature rejected",
                        "path=", path, "reason=", tostring(signature_reason))
                    invalid_paths[#invalid_paths + 1] = path
                end
            end
        end
        for _i, path in ipairs(invalid_paths) do
            cache.values[path] = nil
            remove_path(cache.order, path)
        end
        persisted_store.data = cache
        local ok_flush, err = pcall(persisted_store.flush, persisted_store)
        logger.measure("Library snapshot saved", (now() - started_at) * 1000,
            ok_flush and "cache=written" or "cache=write_failed",
            "entries=", #cache.order,
            "signature_fallbacks=", signature_fallbacks)
        if not ok_flush then logger.warn("Library snapshot write failed", tostring(err)) end
        release_persisted_cache()
    end

    local function cancel_persist()
        pending = { values = {}, order = {} }
        release_persisted_cache()
    end

    local function copy_serializable(value, seen, skipped_key)
        local kind = type(value)
        if kind == "nil" or kind == "string" or kind == "number" or kind == "boolean" then
            return value, true
        end
        if kind ~= "table" or getmetatable(value) ~= nil or seen[value] then
            return nil, false
        end
        seen[value] = true
        local copied = {}
        for key, field_value in pairs(value) do
            local key_kind = type(key)
            if key ~= skipped_key then
                if key_kind ~= "string" and key_kind ~= "number" then
                    seen[value] = nil
                    return nil, false
                end
                local field_copy, ok = copy_serializable(field_value, seen)
                if not ok then
                    seen[value] = nil
                    return nil, false
                end
                copied[key] = field_copy
            end
        end
        seen[value] = nil
        return copied, true
    end

    local function snapshot_item_table(item_table)
        if type(item_table) ~= "table" or #item_table > PERSISTED_ITEM_MAX then return nil end
        local snapshot, seen = {}, {}
        for index, item in ipairs(item_table) do
            if type(item) ~= "table" or type(item.path) ~= "string" then return nil end
            local copied, ok = copy_serializable(item, seen, "bidi_wrap_func")
            if not ok then return nil end
            snapshot[index] = copied
        end
        return snapshot
    end

    local function restore_item_table(snapshot)
        if type(snapshot) ~= "table" or #snapshot > PERSISTED_ITEM_MAX then return nil end
        local ok_bidi, BD = pcall(require, "ui/bidi")
        local restored, seen = {}, {}
        for index, item in ipairs(snapshot) do
            local copied, ok = copy_serializable(item, seen)
            if not ok or type(copied.path) ~= "string" then return nil end
            if ok_bidi and type(copied.attr) == "table" then
                if copied.attr.mode == "file" then
                    copied.bidi_wrap_func = BD.filename
                elseif copied.attr.mode == "directory" then
                    copied.bidi_wrap_func = BD.directory
                end
            end
            restored[index] = copied
        end
        return restored
    end

    local function get_persisted(self, path, key)
        if status_filter_active(self) then return nil, "disk_filtered" end
        if pending.clear or pending.values[path] ~= nil then return nil, "disk_pending" end
        if not persisted_cache and persisted_keys and persisted_keys[path] ~= key then
            return nil, persisted_keys[path] and "disk_stale" or "disk_miss"
        end
        local cache = load_persisted_cache()
        local value = cache.values[path]
        if not value then return nil, "disk_miss" end
        if value.key ~= key then return nil, "disk_stale" end
        if not validate_children(value, path) then return nil, "disk_stale_children" end
        if not value.recursive and not tree_signature_matches(value.tree_signature) then
            return nil, "disk_stale_tree"
        end
        local restored = restore_item_table(value.table)
        if not restored then return nil, "disk_invalid" end
        return {
            key = value.key,
            stable_key = value.stable_key,
            table = restored,
            child_directory_signatures = value.child_directory_signatures,
            calibre_signatures = value.calibre_signatures,
            recursive = value.recursive,
            scanned_at = value.scanned_at,
            scanned_until = value.scanned_until,
            tree_signature_mode = value.tree_signature_mode or "legacy",
        }, "disk_hit"
    end

    local function put_persisted(self, path, value)
        if status_filter_active(self)
                or FileChooser._zen_item_table_cache_persist_owner ~= persist_owner then
            return false
        end
        local snapshot = snapshot_item_table(value.table)
        if not snapshot then return false end
        set_pending(path, {
            key = value.key,
            stable_key = value.stable_key,
            table = snapshot,
            child_directory_signatures = value.child_directory_signatures,
            calibre_signatures = value.calibre_signatures,
            recursive = value.recursive,
            scanned_at = value.scanned_at,
            scanned_until = value.scanned_until,
            tree_signature_mode = value.recursive and "full" or nil,
            needs_tree_signature = not value.recursive,
            requires_full_tree = value.recursive or self.show_flat_view == true
                or (self.show_flat_view == nil and FileChooser.show_flat_view == true),
        })
        return true
    end

    local function clear_persisted_cache()
        pending = { values = {}, order = {}, clear = true }
    end

    local function drop_persisted_path(path)
        if pending.clear then return false end
        if not (persisted_cache or persisted_keys) then load_persisted_cache() end
        local exists = pending.values[path]
            or (persisted_cache and persisted_cache.values[path])
            or (persisted_keys and persisted_keys[path])
        if not exists then return false end
        set_pending(path, false)
        return true
    end

    ctx.persist_owner, ctx.cancel_persist = persist_owner, cancel_persist
    ctx.flush_persisted_cache = flush_persisted_cache
    ctx.get_persisted, ctx.put_persisted = get_persisted, put_persisted
    ctx.clear_persisted_cache, ctx.drop_persisted_path = clear_persisted_cache, drop_persisted_path
end
