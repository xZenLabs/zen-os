-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- TBR index part: the custom order, set from the Order page and kept through moves.
---@param M ZenTbrIndex
---@param ctx table
---@return table
return function(M, ctx)
    local BookStatus = require("common/books/book_status")
    local ConfigManager = require("config/manager")
    local ReadCollection = require("readcollection")
    local util = require("util")
    local ensure_collection, collection_name, clear_results = ctx.ensure_collection, ctx.collection_name,
        ctx.clear_results
    local apply_collection_order, metadata_title = ctx.apply_collection_order, ctx.metadata_title
    local CUSTOM_ORDER_SETTING, MANUAL_COLLATE = ctx.CUSTOM_ORDER_SETTING, ctx.MANUAL_COLLATE
    local P = {}

    ---@param paths_order string[]
    ---@return boolean
    function P.setOrder(paths_order)
        if type(paths_order) ~= "table" or not ensure_collection() then return false end
        local coll_name = collection_name()
        local coll = ReadCollection.coll[coll_name]
        local settings = ReadCollection.coll_settings[coll_name]
        if type(coll) ~= "table" or type(settings) ~= "table" then return false end

        local saved = {}
        local seen = {}
        for _i, path in ipairs(paths_order) do
            if type(path) == "string" and path ~= "" and not seen[path] then
                saved[#saved + 1] = path
                seen[path] = true
            end
        end
        settings[CUSTOM_ORDER_SETTING] = saved
        settings.collate = nil
        settings.collate_reverse = nil

        apply_collection_order(coll_name, saved)
        ReadCollection:write({ [coll_name] = true })

        local config = ConfigManager.get()
        if type(config) == "table" then
            util.tableSetValue(config, MANUAL_COLLATE,
                "group_view", "detail_collate", "to_be_read", "to_be_read")
            util.tableSetValue(config, false,
                "group_view", "detail_reverse", "to_be_read", "to_be_read")
            ConfigManager.save(config)
        end

        ctx.collection_signature = nil
        clear_results(true)
        return true
    end

    ---@param from_path string
    ---@param to_path string
    ---@param recursive? boolean
    ---@return boolean
    function P.moveOrderPath(from_path, to_path, recursive)
        if type(from_path) ~= "string" or from_path == ""
                or type(to_path) ~= "string" or to_path == ""
                or not ensure_collection() then
            return false
        end
        local coll_name = collection_name()
        local settings = ReadCollection.coll_settings[coll_name]
        local order = settings and settings[CUSTOM_ORDER_SETTING]
        if type(order) ~= "table" then return false end
        local from_prefix = from_path:gsub("/+$", "") .. "/"
        local to_prefix = to_path:gsub("/+$", "") .. "/"
        local changed = false
        for index, path in ipairs(order) do
            if path == from_path then
                order[index] = to_path
                changed = true
            elseif recursive == true and type(path) == "string"
                    and path:sub(1, #from_prefix) == from_prefix then
                order[index] = to_prefix .. path:sub(#from_prefix + 1)
                changed = true
            end
        end
        if not changed then return false end
        ReadCollection:write({ [coll_name] = true })
        ctx.collection_signature = nil
        clear_results(true)
        return true
    end

    ---@param options? table
    function P.showOrder(options)
        options = type(options) == "table" and options or {}
        local files = M.getAll({
            include_new = BookStatus.includeNewInTBREnabled(),
            collate = MANUAL_COLLATE,
        })
        local metadata = require("common/data/db_bookinfo").getLightMetadata()
        local items = {}
        for _i, path in ipairs(files) do
            local info = metadata[path] or {}
            items[#items + 1] = {
                text = metadata_title(path, info),
                orig_item = path,
            }
        end

        local _ = require("gettext")
        local settings_resume = options.settings_resume
        if type(settings_resume) == "table" then
            local path = {}
            for _i, key in ipairs(settings_resume.path or {}) do path[#path + 1] = key end
            path[#path + 1] = _("Order")
            settings_resume = {
                opener = settings_resume.opener,
                path = path,
                deferred_parent = settings_resume.deferred_parent,
            }
        end
        require("common/ui/zen_arrange_list").show{
            title = _("Order"),
            item_table = items,
            plugin = options.plugin,
            settings_resume = settings_resume,
            hide_footer_cancel = true,
            callback = function()
                local ordered = {}
                for _i, item in ipairs(items) do ordered[#ordered + 1] = item.orig_item end
                if M.setOrder(ordered) then
                    M.refreshViews(options.plugin)
                    if type(options.on_change) == "function" then
                        options.on_change()
                    end
                end
            end,
        }
    end

    return P
end
